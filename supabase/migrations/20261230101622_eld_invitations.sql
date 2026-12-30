-- ELD.3A. Preserve the FAM API, HMAC, expiry, attempts and locking protocol.
-- The invitation has no health profile. A subsequent owner action creates it.
create or replace function public.create_family_invitation(p_family_id uuid, p_role text)
returns table(invitation_id uuid, code text, expires_at timestamptz)
language plpgsql security definer set search_path = '' as $$
declare
  actor uuid;
  bytes bytea;
  sample_value integer;
  issued timestamptz;
begin
  actor := fam_private.lock_member(p_family_id, true);
  if p_role is null or p_role not in ('caregiver','elderly') then raise invalid_parameter_value; end if;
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

-- Check the current caller only. Never return any membership data to the caller.
create function fam_private.invite_conflict(p_family uuid, p_role text)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select from public.family_members m
    where m.user_id = auth.uid() and m.left_at is null
      and (m.family_id = p_family or m.role = 'elderly' or p_role = 'elderly')
  )
$$;
revoke all on function fam_private.invite_conflict(uuid,text) from public, anon, authenticated, service_role;

-- Preview uses this helper too. Invalid codes return NULL. A valid but
-- incompatible membership returns NULL with HTTP 409 via PostgREST.
-- Raising an exception here would roll back the rate-limit charge.
create or replace function fam_private.lookup_invite(p_code text)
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
    where i.code_hash = digest_hex and i.invited_role in ('caregiver','elderly')
      and i.used_at is null and i.revoked_at is null and i.expires_at > clock_timestamp()
      and f.dissolved_at is null and not exists (
        select from public.family_members m where m.family_id = i.family_id
          and m.user_id = auth.uid() and m.left_at >= i.created_at
      );
  if invitation.id is not null and
     fam_private.invite_conflict(invitation.family_id, invitation.invited_role) then
    perform set_config('response.status','409',true);
    return null;
  end if;
  return invitation;
end;
$$;

create or replace function public.accept_family_invitation(p_code text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  invitation public.family_invitations;
  accepted timestamptz;
  constraint_name_failed text;
begin
  invitation := fam_private.lookup_invite(p_code);
  if invitation.id is null then return null; end if;

  -- Lock family before invitation, just as revoke and dissolution do.
  perform from public.families where id = invitation.family_id and dissolved_at is null for update;
  if not found then return null; end if;
  perform from public.family_invitations where id = invitation.id
    and used_at is null and revoked_at is null for update;
  if not found or exists (
    select from public.family_members where family_id = invitation.family_id
      and user_id = auth.uid() and left_at >= invitation.created_at
  ) then return null; end if;

  accepted := clock_timestamp();
  if accepted >= invitation.expires_at then return null; end if;
  if fam_private.invite_conflict(invitation.family_id, invitation.invited_role) then
    perform set_config('response.status','409',true);
    return null;
  end if;

  -- A competing membership in another family can still win. Roll back just
  -- the claim and membership insert, not the caller's attempt counter.
  begin
    update public.family_invitations set used_at = accepted, accepted_by_user_id = auth.uid()
      where id = invitation.id and used_at is null and revoked_at is null and expires_at > accepted;
    if not found then return null; end if;
    insert into public.family_members (family_id, user_id, role, created_at, updated_at)
      values (invitation.family_id, auth.uid(), invitation.invited_role, accepted, accepted);
  exception when unique_violation or exclusion_violation then
    get stacked diagnostics constraint_name_failed = constraint_name;
    if constraint_name_failed not in ('family_members_active_user',
      'family_members_one_active_elderly','family_members_role_exclusion') then raise; end if;
    perform set_config('response.status','409',true);
    return null;
  end;
  return invitation.family_id;
end;
$$;

-- Archived profiles still belong to their original membership. Rejoining
-- creates a new member_id, never permission to read a previous health record.
create function public.list_unprofiled_elderly(p_family_id uuid)
returns table(member_id uuid, full_name text)
language plpgsql security definer set search_path = '' as $$
begin
  perform fam_private.lock_member(p_family_id, true);
  return query
    select m.id, u.raw_user_meta_data ->> 'full_name'
    from public.family_members m join auth.users u on u.id = m.user_id
    where m.family_id = p_family_id and m.role = 'elderly' and m.left_at is null
      and not exists (
        select from public.elderly_family_profiles p where p.member_id = m.id
      )
    order by m.created_at, m.id;
end;
$$;
revoke all on function public.list_unprofiled_elderly(uuid) from public, anon, service_role;
grant execute on function public.list_unprofiled_elderly(uuid) to authenticated;
