-- FAM.2. Requires Supabase Auth, pgcrypto in extensions and, for codes only,
-- a Vault secret carenest_family_invite_hmac_v1 (32 random bytes as lowercase hex).
-- Keep fam_private outside the Data API. No client has access to this schema.
create schema fam_private;
revoke all on schema fam_private from public, anon, authenticated;

-- FAM.1 already enables RLS. Expose only the columns needed for scoped reads.
-- Invitations remain default-deny. No client table writes, even for owners.
revoke all on public.families, public.family_members, public.family_invitations
  from public, anon, authenticated;

create function public.list_my_families()
returns table(family_id uuid, family_name text, member_id uuid, role text)
language sql stable security definer set search_path = '' as $$
  select f.id, f.name, m.id, m.role
  from public.family_members m join public.families f on f.id = m.family_id
  where m.user_id = (select auth.uid()) and m.left_at is null and f.dissolved_at is null
  order by f.name, f.id
$$;

-- This definer reads as the table owner and only returns the caller's active
-- memberships. Policies never select recursively through a second policy.
create policy families_read_member on public.families for select to authenticated
  using (dissolved_at is null and id in (select x.family_id from public.list_my_families() x));
create policy members_read_family on public.family_members for select to authenticated
  using (left_at is null and family_id in (select x.family_id from public.list_my_families() x));
grant select (id, name) on public.families to authenticated;
grant select (id, family_id, role) on public.family_members to authenticated;

create function public.list_family_members(p_family_id uuid)
returns table(member_id uuid, full_name text, role text)
language sql stable security definer set search_path = '' as $$
  select m.id, u.raw_user_meta_data ->> 'full_name', m.role
  from public.family_members m join auth.users u on u.id = m.user_id
  where m.family_id = p_family_id and m.left_at is null
    and exists (select from public.list_my_families() x where x.family_id = p_family_id)
  order by m.created_at, m.id
$$;

create function public.create_family(p_name text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare result uuid;
begin
  if auth.uid() is null then raise insufficient_privilege; end if;
  if p_name is null or p_name !~ '[^[:space:]]' then raise invalid_parameter_value; end if;
  -- FAM.1's families_add_creator inserts the owner in this same statement.
  insert into public.families(name) values (btrim(p_name)) returning id into result;
  return result;
end;
$$;

-- Serialize changes on the family first, then recheck the caller's authority
-- after any competing removal, transfer, or dissolution has committed.
create function fam_private.lock_member(p_family uuid, p_owner boolean) returns uuid
language plpgsql set search_path = '' as $$
declare actor uuid;
begin
  perform from public.families f where f.id = p_family and f.dissolved_at is null
    and exists (select from public.family_members m where m.family_id = f.id
      and m.user_id = auth.uid() and m.left_at is null and (not p_owner or m.role = 'owner'))
    for update of f;
  if not found then raise insufficient_privilege; end if;
  select id into actor from public.family_members
    where family_id = p_family and user_id = auth.uid() and left_at is null
      and (not p_owner or role = 'owner') for update;
  if not found then raise insufficient_privilege; end if;
  return actor;
end;
$$;

create function public.change_member_role(p_family_id uuid, p_member_id uuid, p_role text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform fam_private.lock_member(p_family_id, true);
  if p_role is null or p_role not in ('caregiver','elderly') then raise invalid_parameter_value; end if;
  update public.family_members set role = p_role where family_id = p_family_id
    and id = p_member_id and left_at is null and role <> 'owner';
  if not found then raise invalid_parameter_value; end if;
end;
$$;

create function public.remove_family_member(p_family_id uuid, p_member_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform fam_private.lock_member(p_family_id, true);
  update public.family_members set left_at = clock_timestamp() where family_id = p_family_id
    and id = p_member_id and left_at is null and role <> 'owner';
  if not found then raise invalid_parameter_value; end if;
end;
$$;

create function public.leave_family(p_family_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare actor uuid;
begin
  actor := fam_private.lock_member(p_family_id, false);
  update public.family_members set left_at = clock_timestamp() where id = actor and role <> 'owner';
  if not found then raise insufficient_privilege; end if;
end;
$$;

create function public.transfer_family_ownership(p_family_id uuid, p_member_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare actor uuid;
begin
  actor := fam_private.lock_member(p_family_id, true);
  perform from public.family_members where id = p_member_id
    and family_id = p_family_id and role = 'caregiver' and left_at is null for update;
  if not found then raise invalid_parameter_value; end if;
  -- FAM.1 checks existence at transaction end. Demote first for its unique index.
  update public.family_members set role = 'caregiver' where id = actor;
  update public.family_members set role = 'owner' where id = p_member_id;
end;
$$;

create function public.dissolve_family(p_family_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare ended timestamptz;
begin
  perform fam_private.lock_member(p_family_id, true);
  ended := clock_timestamp();
  update public.families set dissolved_at = ended where id = p_family_id;
  update public.family_members set left_at = ended where family_id = p_family_id and left_at is null;
  update public.family_invitations set revoked_at = ended
    where family_id = p_family_id and used_at is null and revoked_at is null;
end;
$$;

-- One bounded row per account for both preview and acceptance.
create table fam_private.invite_attempts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  started_at timestamptz not null,
  attempts integer not null check (attempts between 1 and 10)
);
alter table fam_private.invite_attempts enable row level security;
revoke all on fam_private.invite_attempts from public, anon, authenticated;

create function fam_private.charge_attempt() returns void
language plpgsql set search_path = '' as $$
declare cutoff timestamptz := clock_timestamp() - interval '15 minutes';
begin
  if auth.uid() is null then raise insufficient_privilege; end if;
  insert into fam_private.invite_attempts as r values (auth.uid(), clock_timestamp(), 1)
  on conflict (user_id) do update set
    started_at = case when r.started_at <= cutoff then excluded.started_at else r.started_at end,
    attempts = case when r.started_at <= cutoff then 1 else r.attempts + 1 end
  where r.started_at <= cutoff or r.attempts < 10;
  if not found then
    raise sqlstate 'PT429' using message = 'Too many invitation attempts';
  end if;
end;
$$;

create function fam_private.invite_hash(p_code text) returns text
language plpgsql set search_path = '' as $$
declare key_hex text;
begin
  if to_regclass('vault.decrypted_secrets') is not null then
    select decrypted_secret into key_hex from vault.decrypted_secrets
      where name = 'carenest_family_invite_hmac_v1';
  end if;
  if key_hex is null or key_hex !~ '^[0-9a-f]{64}$' then
    raise sqlstate '55000' using message = 'Invitation service not configured';
  end if;
  return encode(extensions.hmac(convert_to(p_code,'UTF8'), decode(key_hex,'hex'), 'sha256'), 'hex');
end;
$$;

create function public.create_family_invitation(p_family_id uuid, p_role text)
returns table(invitation_id uuid, code text, expires_at timestamptz)
language plpgsql security definer set search_path = '' as $$
declare
  actor uuid;
  bytes bytea;
  sample_value integer;
  issued timestamptz;
begin
  actor := fam_private.lock_member(p_family_id, true);
  -- FAM.1 requires a validated profile for elderly. Wait for ELD's same-family FK.
  if p_role is distinct from 'caregiver' then raise invalid_parameter_value; end if;
  for attempt in 1..32 loop
    bytes := extensions.gen_random_bytes(3);
    sample_value := get_byte(bytes,0) * 65536 + get_byte(bytes,1) * 256 + get_byte(bytes,2);
    -- Rejection sampling avoids modulo bias. QR carries the same six characters.
    continue when sample_value >= 16000000;
    code := lpad((sample_value % 1000000)::text, 6, '0');
    issued := clock_timestamp();
    insert into public.family_invitations as i
      (family_id, invited_by_member_id, invited_role, code_hash, created_at, expires_at, updated_at)
      values (p_family_id, actor, p_role, fam_private.invite_hash(code),
        issued, issued + interval '24 hours', issued)
      on conflict (code_hash) do nothing
      returning i.id, i.expires_at into invitation_id, expires_at;
    if found then
      return next;
      return;
    end if;
  end loop;
  raise sqlstate '53000' using message = 'Unable to allocate an invitation';
end;
$$;

create function public.revoke_family_invitation(p_family_id uuid, p_invitation_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform fam_private.lock_member(p_family_id, true);
  update public.family_invitations set revoked_at = clock_timestamp()
    where family_id = p_family_id and id = p_invitation_id
      and used_at is null and revoked_at is null;
  if not found then raise invalid_parameter_value; end if;
end;
$$;

-- Invalid attempts return NULL (no exception that would undo the charge).
-- A code issued before the caller last left cannot silently restore access.
create function fam_private.lookup_invite(p_code text)
returns public.family_invitations language plpgsql set search_path = '' as $$
declare
  digest_hex text;
  invitation public.family_invitations;
begin
  perform fam_private.charge_attempt();
  if p_code is null or p_code !~ '^[0-9]{6}$' then return null; end if;
  digest_hex := fam_private.invite_hash(p_code);
  select i.* into invitation from public.family_invitations i
    join public.families f on f.id = i.family_id
    where i.code_hash = digest_hex and i.invited_role = 'caregiver'
      and i.used_at is null and i.revoked_at is null and i.expires_at > clock_timestamp()
      and f.dissolved_at is null and not exists (
        select from public.family_members m where m.family_id = i.family_id
          and m.user_id = auth.uid() and (m.left_at is null or m.left_at >= i.created_at)
      );
  return invitation;
end;
$$;

create function public.preview_family_invitation(p_code text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare invitation public.family_invitations;
begin
  invitation := fam_private.lookup_invite(p_code);
  if invitation.id is null then return null; end if;
  return (select jsonb_build_object('family_name', f.name, 'role', i.invited_role)
    from public.families f join public.family_invitations i on i.family_id = f.id
    where i.id = invitation.id and f.dissolved_at is null and i.used_at is null
      and i.revoked_at is null and i.expires_at > clock_timestamp());
end;
$$;

create function public.accept_family_invitation(p_code text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  invitation public.family_invitations;
  accepted timestamptz;
begin
  invitation := fam_private.lookup_invite(p_code);
  if invitation.id is null then return null; end if;
  -- Same lock order as removal, revocation and dissolution. Recheck after waiting.
  perform from public.families where id = invitation.family_id and dissolved_at is null for update;
  if not found then return null; end if;
  if exists (select from public.family_members where family_id = invitation.family_id
    and user_id = auth.uid() and (left_at is null or left_at >= invitation.created_at))
    then return null; end if;
  accepted := clock_timestamp();
  update public.family_invitations set used_at = accepted, accepted_by_user_id = auth.uid()
    where id = invitation.id and used_at is null and revoked_at is null and expires_at > accepted;
  if not found then return null; end if;
  insert into public.family_members (family_id, user_id, role, created_at, updated_at)
    values (invitation.family_id, auth.uid(), invitation.invited_role, accepted, accepted);
  return invitation.family_id;
end;
$$;

revoke all on all functions in schema fam_private from public, anon, authenticated;

revoke all on function
  public.list_my_families(),
  public.list_family_members(uuid),
  public.create_family(text),
  public.change_member_role(uuid, uuid, text),
  public.remove_family_member(uuid, uuid),
  public.leave_family(uuid),
  public.transfer_family_ownership(uuid, uuid),
  public.dissolve_family(uuid),
  public.create_family_invitation(uuid, text),
  public.revoke_family_invitation(uuid, uuid),
  public.preview_family_invitation(text),
  public.accept_family_invitation(text)
  from public, anon;
grant execute on function
  public.list_my_families(),
  public.list_family_members(uuid),
  public.create_family(text),
  public.change_member_role(uuid, uuid, text),
  public.remove_family_member(uuid, uuid),
  public.leave_family(uuid),
  public.transfer_family_ownership(uuid, uuid),
  public.dissolve_family(uuid),
  public.create_family_invitation(uuid, text),
  public.revoke_family_invitation(uuid, uuid),
  public.preview_family_invitation(text),
  public.accept_family_invitation(text)
  to authenticated;
