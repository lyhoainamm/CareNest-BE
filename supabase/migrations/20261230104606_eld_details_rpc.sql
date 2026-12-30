-- ELD.3C. Publish functions and ACLs together. Profile IDs are membership-scoped.
do $eld_details$
begin

create or replace function fam_private.eld_guard() returns trigger
language plpgsql set search_path = '' as $$
declare
  stamp timestamptz := clock_timestamp();
  actor uuid := auth.uid();
begin
  if tg_op = 'DELETE' then
    raise exception 'ELD records must be archived' using errcode = '23514';
  end if;
  if tg_op = 'INSERT' then
    new.created_by := actor;
    new.created_at := stamp;
  else
    new.created_by := old.created_by;
    new.created_at := old.created_at;
    if tg_table_name = 'elderly_profiles' then
      if new.user_id <> old.user_id then raise check_violation; end if;
    elsif new.id <> old.id then raise check_violation;
    end if;
  end if;
  new.updated_by := actor;
  new.updated_at := stamp;

  if tg_table_name = 'elderly_profiles' then
    return new;
  elsif tg_table_name = 'elderly_family_profiles' then
    if tg_op = 'UPDATE' and (old.family_id,old.member_id,old.profile_id)
      is distinct from (new.family_id,new.member_id,new.profile_id) then raise check_violation; end if;
    -- Only the internal departure trigger may close a now-inactive membership.
    if not (tg_op = 'UPDATE' and pg_trigger_depth() > 1 and new.archived_at is not null) then
      perform from public.family_members m join public.families f on f.id=m.family_id
        where m.id=new.member_id and m.role='elderly' and m.left_at is null
          and f.dissolved_at is null for update of f,m;
      if not found then raise check_violation; end if;
    end if;
    return new;
  end if;

  if tg_op='UPDATE' and old.family_profile_id <> new.family_profile_id then
    raise check_violation;
  end if;
  if tg_table_name='care_assignments' and tg_op='UPDATE' then
    if old.revoked_at is not null or new.revoked_at is null or
      (old.family_id,old.assigned_by_member_id,old.caregiver_member_id,old.assigned_at)
      is distinct from (new.family_id,new.assigned_by_member_id,new.caregiver_member_id,new.assigned_at)
      then raise check_violation; end if;
    new.revoked_at := stamp;
    return new;
  end if;

  perform from public.elderly_family_profiles
    where id=new.family_profile_id and archived_at is null for update;
  if not found then raise check_violation; end if;
  if tg_table_name='emergency_contacts' then
    -- A primary-only switch keeps an existing snapshot even after the member leaves.
    if new.member_id is not null and new.archived_at is null and not (
      tg_op = 'UPDATE' and old.archived_at is null and old.is_primary <> new.is_primary
      and (new.member_id,new.family_id,new.full_name,new.relationship,new.phone)
        is not distinct from (old.member_id,old.family_id,old.full_name,old.relationship,old.phone)
    ) then
      perform from public.family_members where id=new.member_id and family_id=new.family_id
        and left_at is null for update;
      if not found then raise check_violation; end if;
    end if;
  elsif tg_table_name='care_assignments' then
    perform from public.family_members where id=new.assigned_by_member_id
      and family_id=new.family_id and role='owner' and user_id=actor and left_at is null for update;
    if not found then raise check_violation; end if;
    perform from public.family_members where id=new.caregiver_member_id
      and family_id=new.family_id and role='caregiver' and left_at is null for update;
    if not found or new.revoked_at is not null then raise check_violation; end if;
    new.assigned_at := stamp;
  end if;
  return new;
end;
$$;

create function public.get_elderly_details(p_family_id uuid, p_profile_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'conditions', coalesce((
      select jsonb_agg(jsonb_build_object('id',id,'name',name,'notes',notes) order by created_at,id)
      from public.elderly_conditions where family_profile_id=p.id and archived_at is null
    ), '[]'::jsonb),
    'allergies', coalesce((
      select jsonb_agg(jsonb_build_object('id',id,'name',name,'notes',notes) order by created_at,id)
      from public.elderly_allergies where family_profile_id=p.id and archived_at is null
    ), '[]'::jsonb),
    'contacts', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id',id,'member_id',member_id,'full_name',full_name,'relationship',relationship,
        'phone',phone,'is_primary',is_primary
      ) order by is_primary desc,created_at,id)
      from public.emergency_contacts
      where family_id=p.family_id and family_profile_id=p.id and archived_at is null
    ), '[]'::jsonb)
  ) from fam_private.eld_visible(p_family_id) p where p.id=p_profile_id
$$;

-- Omitted fields survive edits. Only explicit JSON null clears optional fields.
create function fam_private.eld_check_fields(data jsonb, allowed text[])
returns void language plpgsql immutable set search_path = '' as $$
begin
  if jsonb_typeof(data) is distinct from 'object' or data='{}'::jsonb then
    raise invalid_parameter_value;
  end if;
  if exists (select from jsonb_each(data)
    where key <> all(allowed) or jsonb_typeof(value) not in ('string','null')) then
    raise invalid_parameter_value;
  end if;
end;
$$;
revoke all on function fam_private.eld_check_fields(jsonb,text[]) from public,anon,authenticated,service_role;

create function public.save_elderly_item(
  p_family_id uuid, p_profile_id uuid, p_kind text, p_data jsonb, p_item_id uuid default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  result uuid;
  label text := btrim(p_data->>'name');
  note text := p_data->>'notes';
begin
  perform fam_private.eld_lock_profile(p_family_id,p_profile_id,false);
  perform fam_private.eld_check_fields(p_data,array['name','notes']);
  if (p_item_id is null or p_data ? 'name') and coalesce(label,'') !~ '[^[:space:]]' then
    raise invalid_parameter_value;
  end if;
  case p_kind
    when 'condition' then
      if p_item_id is null then
        insert into public.elderly_conditions(family_profile_id,name,notes)
        values(p_profile_id,label,note) returning id into result;
      else
        update public.elderly_conditions set name=coalesce(label,name),
          notes=case when p_data ? 'notes' then note else notes end
        where id=p_item_id and family_profile_id=p_profile_id and archived_at is null
        returning id into result;
      end if;
    when 'allergy' then
      if p_item_id is null then
        insert into public.elderly_allergies(family_profile_id,name,notes)
        values(p_profile_id,label,note) returning id into result;
      else
        update public.elderly_allergies set name=coalesce(label,name),
          notes=case when p_data ? 'notes' then note else notes end
        where id=p_item_id and family_profile_id=p_profile_id and archived_at is null
        returning id into result;
      end if;
    else raise invalid_parameter_value;
  end case;
  if result is null then raise insufficient_privilege; end if;
  return result;
end;
$$;

create function public.save_emergency_contact(
  p_family_id uuid, p_profile_id uuid, p_data jsonb, p_contact_id uuid default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  c public.emergency_contacts;
begin
  perform fam_private.eld_lock_profile(p_family_id,p_profile_id,false);
  perform fam_private.eld_check_fields(p_data,array['member_id','full_name','relationship','phone']);
  if p_contact_id is not null then
    select * into c from public.emergency_contacts
    where id=p_contact_id and family_id=p_family_id and family_profile_id=p_profile_id
      and archived_at is null for update;
    if not found then raise insufficient_privilege; end if;
  end if;

  c := jsonb_populate_record(c,p_data);
  if coalesce(c.full_name,'') !~ '[^[:space:]]' or coalesce(c.relationship,'') !~ '[^[:space:]]'
    or coalesce(c.phone,'') !~ '[0-9]' then raise invalid_parameter_value; end if;
  if c.member_id is not null then
    perform from public.family_members
    where family_id=p_family_id and id=c.member_id and left_at is null for update;
    if not found then raise insufficient_privilege; end if;
  end if;

  if p_contact_id is null then
    insert into public.emergency_contacts(
      family_id,family_profile_id,member_id,full_name,relationship,phone,is_primary
    ) values (
      p_family_id,p_profile_id,c.member_id,btrim(c.full_name),btrim(c.relationship),btrim(c.phone),
      not exists (select from public.emergency_contacts
        where family_profile_id=p_profile_id and archived_at is null)
    ) returning id into c.id;
  else
    update public.emergency_contacts set member_id=c.member_id,full_name=btrim(c.full_name),
      relationship=btrim(c.relationship),phone=btrim(c.phone)
    where id=c.id;
  end if;
  return c.id;
exception when data_exception then raise invalid_parameter_value;
end;
$$;

create function public.set_primary_emergency_contact(
  p_family_id uuid, p_profile_id uuid, p_contact_id uuid
) returns void language plpgsql security definer set search_path = '' as $$
declare
  already_primary boolean;
begin
  perform fam_private.eld_lock_profile(p_family_id,p_profile_id,false);
  select is_primary into already_primary from public.emergency_contacts
  where family_id=p_family_id and family_profile_id=p_profile_id and id=p_contact_id
    and archived_at is null for update;
  if not found then raise insufficient_privilege; end if;
  if already_primary then return; end if;

  -- Consume RETURNING before promotion to respect the partial unique index.
  with demoted as (
    update public.emergency_contacts set is_primary=false
    where family_profile_id=p_profile_id and archived_at is null and is_primary
    returning id
  )
  update public.emergency_contacts set is_primary=true
  where id=p_contact_id and exists (select from demoted);
  if not found then raise check_violation; end if;
end;
$$;

create function public.archive_elderly_item(
  p_family_id uuid, p_profile_id uuid, p_kind text, p_item_id uuid
) returns void language plpgsql security definer set search_path = '' as $$
declare
  removed uuid;
begin
  perform fam_private.eld_lock_profile(p_family_id,p_profile_id,false);
  case p_kind
    when 'condition' then
      update public.elderly_conditions set archived_at=clock_timestamp()
      where id=p_item_id and family_profile_id=p_profile_id and archived_at is null
      returning id into removed;
    when 'allergy' then
      update public.elderly_allergies set archived_at=clock_timestamp()
      where id=p_item_id and family_profile_id=p_profile_id and archived_at is null
      returning id into removed;
    when 'contact' then
      with archived as (
        update public.emergency_contacts set archived_at=clock_timestamp()
        where id=p_item_id and family_id=p_family_id and family_profile_id=p_profile_id
          and archived_at is null returning id,is_primary
      ), promoted as (
        update public.emergency_contacts set is_primary=true
        where (select is_primary from archived) and id=(
          select id from public.emergency_contacts
          where family_profile_id=p_profile_id and archived_at is null and id<>p_item_id
          order by created_at,id limit 1
        )
      )
      select id into removed from archived;
    else raise invalid_parameter_value;
  end case;
  if removed is null then raise insufficient_privilege; end if;
end;
$$;

revoke all on function public.get_elderly_details(uuid,uuid),
  public.save_elderly_item(uuid,uuid,text,jsonb,uuid),
  public.save_emergency_contact(uuid,uuid,jsonb,uuid),
  public.set_primary_emergency_contact(uuid,uuid,uuid),
  public.archive_elderly_item(uuid,uuid,text,uuid)
  from public,anon,service_role;
grant execute on function public.get_elderly_details(uuid,uuid),
  public.save_elderly_item(uuid,uuid,text,jsonb,uuid),
  public.save_emergency_contact(uuid,uuid,jsonb,uuid),
  public.set_primary_emergency_contact(uuid,uuid,uuid),
  public.archive_elderly_item(uuid,uuid,text,uuid)
  to authenticated;
end;
$eld_details$;
