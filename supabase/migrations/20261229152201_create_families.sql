-- FAM.1. Client access remains closed until the FAM.2 RPCs and policies.
create table public.families (
  id uuid primary key default gen_random_uuid(),
  name text not null check (name ~ '[^[:space:]]'),
  dissolved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (dissolved_at is null or dissolved_at >= created_at)
);
alter table public.families enable row level security;
revoke all on public.families from public, anon, authenticated;

create table public.family_members (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id),
  user_id uuid not null references auth.users(id),
  role text not null check (role in ('owner', 'caregiver', 'elderly')),
  left_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (left_at is null or left_at >= created_at),
  unique (family_id, id)
);
alter table public.family_members enable row level security;
revoke all on public.family_members from public, anon, authenticated;

comment on column public.family_members.role is
  'Family authorization uses active membership only. Auth full_name metadata is display-only.';

create unique index family_members_active_user
  on public.family_members (family_id, user_id) where left_at is null;
create unique index family_members_active_owner
  on public.family_members (family_id) where left_at is null and role = 'owner';
create index family_members_user on public.family_members (user_id, family_id);

create table public.family_invitations (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families(id),
  invited_by_member_id uuid not null,
  elderly_profile_id uuid,
  invited_role text not null check (invited_role in ('caregiver', 'elderly')),
  code_hash text not null unique check (code_hash ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '24 hours'),
  revoked_at timestamptz,
  used_at timestamptz,
  accepted_by_user_id uuid references auth.users(id),
  updated_at timestamptz not null default now(),
  foreign key (family_id, invited_by_member_id)
    references public.family_members (family_id, id),
  check ((invited_role = 'elderly') = (elderly_profile_id is not null)),
  check (isfinite(created_at) and expires_at = created_at + interval '24 hours'),
  check ((used_at is null) = (accepted_by_user_id is null)),
  check (used_at is null or (used_at >= created_at and used_at < expires_at)),
  check (revoked_at is null or (used_at is null and revoked_at >= created_at))
);
alter table public.family_invitations enable row level security;
revoke all on public.family_invitations from public, anon, authenticated;

comment on column public.family_invitations.elderly_profile_id is
  'ELD must add a same-family profile FK and check linkage before enabling elderly invitations.';
comment on column public.family_invitations.code_hash is
  'FAM.2: lowercase hex HMAC-SHA256 of the same six digits for QR and manual input. Keep the key outside tables. Never store the code.';
-- FAM.2 locks the family and invitation, verifies owner/expiry using server time,
-- exposes only family name and invited role for preview, and consumes once atomically.
create index family_invitations_issuer
  on public.family_invitations (family_id, invited_by_member_id);
create index family_invitations_recipient
  on public.family_invitations (accepted_by_user_id) where accepted_by_user_id is not null;

-- Invoker triggers run under the trusted writer, never as a privileged API.
create function public.fam_stamp_update() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := statement_timestamp();
  return new;
end;
$$;
revoke all on function public.fam_stamp_update() from public, anon, authenticated;

create trigger families_stamp before update on public.families
  for each row execute function public.fam_stamp_update();
create trigger family_members_stamp before update on public.family_members
  for each row execute function public.fam_stamp_update();
create trigger family_invitations_stamp before update on public.family_invitations
  for each row execute function public.fam_stamp_update();

create function public.fam_add_creator() returns trigger
language plpgsql set search_path = '' as $$
begin
  insert into public.family_members (family_id, user_id, role)
  values (new.id, auth.uid(), 'owner');
  return new;
end;
$$;
revoke all on function public.fam_add_creator() from public, anon, authenticated;
create trigger families_add_creator after insert on public.families
  for each row execute function public.fam_add_creator();

-- The partial index enforces at most one owner. Check existence at commit
-- so demotion and promotion can occur in separate statements of one transfer.
create function public.fam_require_owner() returns trigger
language plpgsql set search_path = '' as $$
declare
  target uuid;
begin
  if tg_table_name = 'families' then
    target := new.id;
  else
    target := old.family_id;
  end if;
  perform 1 from public.families where id = target and dissolved_at is null for update;
  if found and not exists (
    select 1 from public.family_members
    where family_id = target and role = 'owner' and left_at is null
  ) then
    raise exception 'Active family requires an owner' using errcode = '23514';
  end if;
  return null;
end;
$$;
revoke all on function public.fam_require_owner() from public, anon, authenticated;
create constraint trigger families_require_owner
  after insert or update on public.families deferrable initially deferred
  for each row execute function public.fam_require_owner();
create constraint trigger family_members_require_owner
  after update or delete on public.family_members deferrable initially deferred
  for each row when (old.role = 'owner' and old.left_at is null)
  execute function public.fam_require_owner();

-- Rejoining always creates a new membership. Terminal invitations cannot be reused.
create function public.fam_guard_history() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_table_name = 'family_members' then
    if old.left_at is not null or (old.family_id, old.user_id) is distinct from
       (new.family_id, new.user_id) then
      raise exception 'Membership identity or history is immutable' using errcode = '23514';
    end if;
  elsif old.used_at is not null or old.revoked_at is not null or
    (old.family_id, old.invited_by_member_id, old.invited_role, old.elderly_profile_id,
     old.code_hash, old.created_at, old.expires_at) is distinct from
    (new.family_id, new.invited_by_member_id, new.invited_role, new.elderly_profile_id,
     new.code_hash, new.created_at, new.expires_at) then
    raise exception 'Invitation cannot be rewritten' using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke all on function public.fam_guard_history() from public, anon, authenticated;
create trigger family_members_history before update on public.family_members
  for each row execute function public.fam_guard_history();
create trigger family_invitations_history before update on public.family_invitations
  for each row execute function public.fam_guard_history();
