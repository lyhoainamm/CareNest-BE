-- Keep the lock, preflight and all DDL in one atomic statement even when
-- the CLI submits statements separately. Let errors abort the whole block.
do $eld_migration$
begin
  lock table public.family_members, public.family_invitations in share row exclusive mode;
  if exists (select user_id from public.family_members where left_at is null
    group by user_id having count(*) > 1 and bool_or(role = 'elderly'))
    or exists (select from public.family_invitations where elderly_profile_id is not null)
  then raise exception 'ELD preflight failed; review existing memberships and invitations'
    using errcode = '23514'; end if;

-- Keep the legacy column for fam_guard_history. A profile is created AFTER joining.
-- Issuing and accepting elderly invitations remains disabled until the RPC phase.
alter table public.family_invitations
  drop constraint family_invitations_check,
  add constraint invitations_no_prelinked_profile check (elderly_profile_id is null);
comment on column public.family_invitations.elderly_profile_id is
  'Reserved, always NULL. No profile link before joining.';

create extension if not exists btree_gist with schema extensions;
create unique index family_members_one_active_elderly on public.family_members(user_id)
  where left_at is null and role = 'elderly';
-- Different role classes conflict for the same user. Multiple non-elderly rows remain valid.
alter table public.family_members
  add constraint family_members_role_exclusion exclude using gist
    (user_id with =, ((role = 'elderly')::integer) with <>) where (left_at is null),
  add constraint family_members_account_key unique(family_id, id, user_id);

create function fam_private.eld_role_guard() returns trigger
language plpgsql set search_path = '' as $$
begin
  if (old.role = 'elderly') <> (new.role = 'elderly') then
    raise exception 'Leave and rejoin to change elderly status' using errcode = '23514';
  end if;
  return new;
end;
$$;
create trigger eld_role_guard before update of role on public.family_members
  for each row execute function fam_private.eld_role_guard();

-- Shared primary key: no family-specific or health data on the permanent identity.
create table public.elderly_profiles (
  user_id uuid primary key references auth.users(id),
  created_by uuid not null references auth.users(id),
  updated_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.elderly_family_profiles (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id),
  member_id uuid not null unique,
  profile_id uuid not null references public.elderly_profiles(user_id),
  full_name text not null check (full_name ~ '[^[:space:]]'),
  birth_date date check (isfinite(birth_date) and birth_date <= current_date),
  gender text,
  photo_path text,
  address text,
  phone text,
  blood_type text,
  height_cm numeric(6,2) check (height_cm > 0 and height_cm <> 'NaN'),
  weight_kg numeric(6,2) check (weight_kg > 0 and weight_kg <> 'NaN'),
  health_notes text,
  archived_at timestamptz,
  created_by uuid not null references auth.users(id),
  updated_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(family_id,id),
  foreign key (family_id,member_id,profile_id)
    references public.family_members(family_id,id,user_id)
);
create unique index elderly_current_profile on public.elderly_family_profiles(profile_id)
  where archived_at is null;
create index elderly_profile_history on public.elderly_family_profiles(profile_id,created_at);

create table public.elderly_conditions (
  id uuid primary key default gen_random_uuid(),
  family_profile_id uuid not null references public.elderly_family_profiles(id),
  name text not null check (name ~ '[^[:space:]]'),
  notes text,
  archived_at timestamptz,
  created_by uuid not null references auth.users(id),
  updated_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index elderly_conditions_profile on public.elderly_conditions(family_profile_id);

create table public.elderly_allergies (
  id uuid primary key default gen_random_uuid(),
  family_profile_id uuid not null references public.elderly_family_profiles(id),
  name text not null check (name ~ '[^[:space:]]'),
  notes text,
  archived_at timestamptz,
  created_by uuid not null references auth.users(id),
  updated_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index elderly_allergies_profile on public.elderly_allergies(family_profile_id);

-- Snapshot contact details, even for linked members; never expose auth.users.
create table public.emergency_contacts (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null,
  family_profile_id uuid not null,
  member_id uuid,
  full_name text not null check (full_name ~ '[^[:space:]]'),
  relationship text not null check (relationship ~ '[^[:space:]]'),
  phone text not null check (phone ~ '[0-9]'),
  is_primary boolean not null default false,
  archived_at timestamptz,
  created_by uuid not null references auth.users(id),
  updated_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (family_id,family_profile_id) references public.elderly_family_profiles(family_id,id),
  foreign key (family_id,member_id) references public.family_members(family_id,id)
);
create unique index emergency_contacts_primary on public.emergency_contacts(family_profile_id)
  where archived_at is null and is_primary;
create index emergency_contacts_profile on public.emergency_contacts(family_profile_id);
create index emergency_contacts_member on public.emergency_contacts(family_id,member_id);

create table public.care_assignments (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null,
  family_profile_id uuid not null,
  caregiver_member_id uuid not null,
  assigned_by_member_id uuid not null,
  assigned_at timestamptz not null default now(),
  revoked_at timestamptz check (revoked_at >= assigned_at),
  created_by uuid not null references auth.users(id),
  updated_by uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (family_id,family_profile_id) references public.elderly_family_profiles(family_id,id),
  foreign key (family_id,caregiver_member_id) references public.family_members(family_id,id),
  foreign key (family_id,assigned_by_member_id) references public.family_members(family_id,id)
);
create unique index care_assignments_active on public.care_assignments(caregiver_member_id,family_profile_id)
  where revoked_at is null;
create index care_assignments_profile on public.care_assignments(family_profile_id);
create index care_assignments_caregiver on public.care_assignments(family_id,caregiver_member_id);
create index care_assignments_issuer on public.care_assignments(family_id,assigned_by_member_id);

-- Family-specific records cannot be moved to another person or membership.
create function fam_private.eld_guard() returns trigger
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
    if new.member_id is not null and new.archived_at is null then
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

-- Parent row locked in eld_guard; allow a primary change within one transaction.
create function fam_private.eld_primary_contact() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if exists (
    select from public.emergency_contacts where family_profile_id=new.family_profile_id
      and archived_at is null having count(*) > 0 and count(*) filter (where is_primary) <> 1
  ) then raise exception 'One primary contact required' using errcode='23514'; end if;
  return null;
end;
$$;
create constraint trigger eld_primary_contact after insert or update on public.emergency_contacts
  deferrable initially deferred for each row execute function fam_private.eld_primary_contact();

create function fam_private.eld_close_access() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_table_name='family_members' then
    if old.role='elderly' and new.left_at is not null then
      update public.elderly_family_profiles set archived_at=clock_timestamp()
        where member_id=old.id and archived_at is null;
    elsif old.role='caregiver' and (new.left_at is not null or new.role <> 'caregiver') then
      update public.care_assignments set revoked_at=clock_timestamp()
        where caregiver_member_id=old.id and revoked_at is null;
    end if;
  else
    update public.care_assignments set revoked_at=clock_timestamp()
      where family_profile_id=new.id and revoked_at is null;
  end if;
  return null;
end;
$$;
create trigger eld_member_exit after update of role,left_at on public.family_members
  for each row execute function fam_private.eld_close_access();
create trigger eld_archive after update of archived_at on public.elderly_family_profiles
  for each row when (old.archived_at is null and new.archived_at is not null)
  execute function fam_private.eld_close_access();

revoke all on function fam_private.eld_role_guard(), fam_private.eld_guard(),
  fam_private.eld_primary_contact(), fam_private.eld_close_access()
  from public, anon, authenticated, service_role;

alter table public.elderly_profiles enable row level security;
revoke all on public.elderly_profiles from public, anon, authenticated;
create trigger eld_guard before insert or update or delete on public.elderly_profiles
  for each row execute function fam_private.eld_guard();

alter table public.elderly_family_profiles enable row level security;
revoke all on public.elderly_family_profiles from public, anon, authenticated;
create trigger eld_guard before insert or update or delete on public.elderly_family_profiles
  for each row execute function fam_private.eld_guard();

alter table public.elderly_conditions enable row level security;
revoke all on public.elderly_conditions from public, anon, authenticated;
create trigger eld_guard before insert or update or delete on public.elderly_conditions
  for each row execute function fam_private.eld_guard();

alter table public.elderly_allergies enable row level security;
revoke all on public.elderly_allergies from public, anon, authenticated;
create trigger eld_guard before insert or update or delete on public.elderly_allergies
  for each row execute function fam_private.eld_guard();

alter table public.emergency_contacts enable row level security;
revoke all on public.emergency_contacts from public, anon, authenticated;
create trigger eld_guard before insert or update or delete on public.emergency_contacts
  for each row execute function fam_private.eld_guard();

alter table public.care_assignments enable row level security;
revoke all on public.care_assignments from public, anon, authenticated;
create trigger eld_guard before insert or update or delete on public.care_assignments
  for each row execute function fam_private.eld_guard();
end;
$eld_migration$;
