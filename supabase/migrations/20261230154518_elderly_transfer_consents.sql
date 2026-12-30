-- ELD.3E: no pending row until the elderly member makes a decision.
do $transfer$
begin
create unique index eld_source_identity on public.elderly_family_profiles(id,profile_id);

create table public.elderly_transfer_consents (
  id uuid primary key default gen_random_uuid(),
  elderly_id uuid not null references public.elderly_profiles(user_id),
  source_profile_id uuid not null,
  family_id uuid not null,
  member_id uuid not null,
  data_version text not null check (data_version ~ '^[a-f0-9]{64}$'),
  status text not null check (status in ('approved','declined','revoked','invalidated','accepted')),
  decided_by uuid not null references auth.users(id) check (decided_by=elderly_id),
  decided_at timestamptz not null default clock_timestamp(),
  accepted_by uuid references auth.users(id),
  accepted_at timestamptz,
  closed_by uuid references auth.users(id),
  closed_at timestamptz,
  close_reason text,
  unique(member_id,data_version),
  foreign key(source_profile_id,elderly_id) references public.elderly_family_profiles(id,profile_id),
  foreign key(family_id,member_id,elderly_id) references public.family_members(family_id,id,user_id),
  check ((status='accepted')=(accepted_by is not null) and (status='accepted')=(accepted_at is not null)),
  check ((status in ('revoked','invalidated'))=(closed_at is not null)
    and (closed_at is null)=(closed_by is null) and (closed_at is null)=(close_reason is null)),
  check (status<>'revoked' or (closed_by=elderly_id and close_reason='withdrawn')),
  check (status<>'invalidated' or close_reason in ('membership_ended','profile_created'))
);
alter table public.elderly_transfer_consents enable row level security;
revoke all on public.elderly_transfer_consents from public,anon,authenticated,service_role;
create unique index eld_one_transfer on public.elderly_transfer_consents(member_id)
  where status in ('approved','accepted');
create index eld_decisions on public.elderly_transfer_consents(member_id,decided_at);
create index eld_source_decisions on public.elderly_transfer_consents(source_profile_id);

-- All FAM exit paths close the membership, including dissolution.
create function fam_private.eld_end_transfer() returns trigger
language plpgsql security definer set search_path = '' as $$
declare target uuid; reason text;
begin
  if tg_table_name='family_members' then
    target := new.id;
    reason := 'membership_ended';
  else
    target := new.member_id;
    reason := 'profile_created';
  end if;
  update public.elderly_transfer_consents set status='invalidated',
    closed_by=auth.uid(),closed_at=clock_timestamp(),close_reason=reason
    where member_id=target and status='approved';
  return new;
end;
$$;
create trigger eld_transfer_exit after update of left_at on public.family_members
  for each row when (old.left_at is null and new.left_at is not null and old.role='elderly')
  execute function fam_private.eld_end_transfer();
create trigger eld_transfer_profile after insert on public.elderly_family_profiles
  for each row execute function fam_private.eld_end_transfer();

-- A single allowlist for preview and copy. Archived sources are read-only.
-- Each decision advances the revision once, and closing it advances it again.
-- Only receipt checks exclude the approved row itself to reconstruct the
-- original preview. No caller can supply a revision or select a source.
create function fam_private.eld_source(target uuid, approved_id uuid default null)
returns table(source_id uuid, payload jsonb, version text)
language sql stable set search_path = '' as $$
  with revision as (
    select count(*) + count(closed_at) + count(accepted_at) as epoch
    from public.elderly_transfer_consents
    where member_id=target and id is distinct from approved_id
  ), latest as (
    select p.id
    from public.family_members m
    join public.families f on f.id=m.family_id and f.dissolved_at is null
    join public.elderly_family_profiles p on p.profile_id=m.user_id and p.archived_at is not null
    join public.family_members old_member on old_member.id=p.member_id and old_member.left_at is not null
    where m.id=target and m.role='elderly' and m.left_at is null
      and not exists(select from public.elderly_family_profiles where member_id=m.id)
    order by old_member.left_at desc,p.created_at desc
    fetch first 1 row with ties
  ), previous as (
    select p.id, jsonb_build_object(
      'full_name',p.full_name,'birth_date',p.birth_date,'gender',p.gender,
      'blood_type',p.blood_type,'height_cm',p.height_cm,'weight_kg',p.weight_kg,
      'health_notes',p.health_notes,
      'conditions',coalesce((select jsonb_agg(jsonb_build_object('name',name,'notes',notes) order by id)
        from public.elderly_conditions where family_profile_id=p.id and archived_at is null),'[]'::jsonb),
      'allergies',coalesce((select jsonb_agg(jsonb_build_object('name',name,'notes',notes) order by id)
        from public.elderly_allergies where family_profile_id=p.id and archived_at is null),'[]'::jsonb)
    ) as data
    from public.elderly_family_profiles p join latest on latest.id=p.id
    where (select count(*) from latest)=1
  )
  select id,data,encode(sha256(convert_to(
    target::text||id::text||epoch::text||':'||data::text,'UTF8')),'hex')
  from previous cross join revision
$$;

create function public.preview_elderly_transfer(p_family_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select s.payload || jsonb_build_object('version',s.version,'consent_id',c.id)
  from public.family_members m
  cross join lateral fam_private.eld_source(m.id) s
  left join public.elderly_transfer_consents c on c.member_id=m.id and c.status='approved'
  where m.family_id=p_family_id and m.user_id=auth.uid() and m.role='elderly' and m.left_at is null
$$;

create function public.decide_elderly_transfer(p_family_id uuid,p_version text,p_approve boolean)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  target uuid := fam_private.lock_member(p_family_id,false);
  source uuid;
  result uuid;
begin
  if exists(select from public.elderly_transfer_consents
    where member_id=target and status in ('approved','accepted')) then raise insufficient_privilege; end if;
  select source_id into source from fam_private.eld_source(target) where version=p_version;
  if not found or p_approve is null then raise insufficient_privilege; end if;
  insert into public.elderly_transfer_consents(
    elderly_id,source_profile_id,family_id,member_id,data_version,status,decided_by
  ) values(auth.uid(),source,p_family_id,target,p_version,
    case when p_approve then 'approved' else 'declined' end,auth.uid())
  on conflict do nothing returning id into result;
  if result is null then raise insufficient_privilege; end if;
  return result;
end;
$$;

create function public.revoke_elderly_transfer(p_family_id uuid,p_consent_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare target uuid := fam_private.lock_member(p_family_id,false);
begin
  update public.elderly_transfer_consents set status='revoked',closed_at=clock_timestamp(),
    closed_by=auth.uid(),close_reason='withdrawn'
  where id=p_consent_id and member_id=target and family_id=p_family_id
    and elderly_id=auth.uid() and status='approved';
  if not found then raise insufficient_privilege; end if;
end;
$$;

-- No disclosure of earlier families or refusals to the receiving owner.
create function public.pending_elderly_transfer(p_family_id uuid,p_member_id uuid)
returns uuid language sql stable security definer set search_path = '' as $$
  select c.id from public.elderly_transfer_consents c
  join public.family_members actor on actor.family_id=c.family_id
    and actor.user_id=auth.uid() and actor.left_at is null and actor.role='owner'
  join lateral fam_private.eld_source(c.member_id,c.id) s
    on s.source_id=c.source_profile_id and s.version=c.data_version
  where c.family_id=p_family_id and c.member_id=p_member_id and c.status='approved'
$$;

create function public.accept_elderly_transfer(p_family_id uuid,p_member_id uuid,p_consent_id uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  data jsonb;
  dest uuid;
begin
  -- Same lock order as create_elderly_profile and FAM membership changes.
  perform fam_private.lock_member(p_family_id,true);
  select s.payload into data from public.elderly_transfer_consents c
    join lateral fam_private.eld_source(c.member_id,c.id) s
      on s.source_id=c.source_profile_id and s.version=c.data_version
    where c.id=p_consent_id and c.status='approved'
      and c.family_id=p_family_id and c.member_id=p_member_id for update of c;
  if not found then raise insufficient_privilege; end if;

  -- Claim before the profile-insert trigger. Any copy failure rolls back the claim.
  update public.elderly_transfer_consents set status='accepted',
    accepted_by=auth.uid(),accepted_at=clock_timestamp() where id=p_consent_id;
  dest := public.create_elderly_profile(p_family_id,p_member_id,jsonb_build_object(
    'full_name',data->'full_name','birth_date',data->'birth_date','gender',data->'gender',
    'blood_type',data->'blood_type','height_cm',data->'height_cm',
    'weight_kg',data->'weight_kg','health_notes',data->'health_notes'
  ));
  insert into public.elderly_conditions(family_profile_id,name,notes)
    select dest,name,notes from jsonb_to_recordset(data->'conditions') as item(name text,notes text);
  insert into public.elderly_allergies(family_profile_id,name,notes)
    select dest,name,notes from jsonb_to_recordset(data->'allergies') as item(name text,notes text);
  return dest;
exception when data_exception or integrity_constraint_violation then
  raise invalid_parameter_value using message='Transfer unavailable';
end;
$$;

revoke all on function fam_private.eld_end_transfer(),fam_private.eld_source(uuid,uuid)
  from public,anon,authenticated,service_role;
revoke all on function public.preview_elderly_transfer(uuid),
  public.decide_elderly_transfer(uuid,text,boolean),public.revoke_elderly_transfer(uuid,uuid),
  public.pending_elderly_transfer(uuid,uuid),public.accept_elderly_transfer(uuid,uuid,uuid) from public,anon,service_role;
grant execute on function public.preview_elderly_transfer(uuid),
  public.decide_elderly_transfer(uuid,text,boolean),public.revoke_elderly_transfer(uuid,uuid),
  public.pending_elderly_transfer(uuid,uuid),public.accept_elderly_transfer(uuid,uuid,uuid) to authenticated;
end;
$transfer$;
