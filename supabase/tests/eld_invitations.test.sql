-- Local Supabase only. All accounts, test secrets and invitations roll back.
begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

do $$
begin
  if not exists (select from vault.decrypted_secrets where name='carenest_family_invite_hmac_v1') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32),'hex'),'carenest_family_invite_hmac_v1');
  end if;
end;
$$;

-- Test identities: A and B own separate families, C cares for B, D and E are new.
insert into auth.users(id)
select ('31000000-0000-4000-8000-00000000000' || n)::uuid from generate_series(1,5) n;
set local role authenticated;
do $$
declare
  prefix constant text := '31000000-0000-4000-8000-00000000000';
  a uuid;
  b uuid;
  m uuid;
  invite record;
  other record;
  helper record;
  revoked record;
begin
  perform set_config('request.jwt.claim.sub',prefix||'1',true);
  a := public.create_family('A');
  select * into strict invite from public.create_family_invitation(a,'elderly');
  if invite.code is null or invite.code !~ '^[0-9]{6}$' then raise exception 'code format'; end if;
  select * into strict revoked from public.create_family_invitation(a,'elderly');
  perform public.revoke_family_invitation(a,revoked.invitation_id);

  perform set_config('request.jwt.claim.sub',prefix||'2',true);
  b := public.create_family('B');
  select * into strict helper from public.create_family_invitation(b,'caregiver');
  select * into strict other from public.create_family_invitation(b,'elderly');
  perform set_config('response.status','',true);
  if public.accept_family_invitation(invite.code) is not null
    or current_setting('response.status',true) is distinct from '409' then raise exception 'owner joined as elderly'; end if;

  perform set_config('request.jwt.claim.sub',prefix||'3',true);
  if public.accept_family_invitation(helper.code) is distinct from b then raise exception 'caregiver join'; end if;
  begin
    perform public.create_family_invitation(b,'elderly');
    raise exception 'caregiver issued invitation';
  exception when insufficient_privilege then null; end;
  perform set_config('response.status','',true);
  if public.preview_family_invitation(invite.code) is not null
    or current_setting('response.status',true) is distinct from '409' then raise exception 'ineligible preview'; end if;
  perform set_config('response.status','',true);
  if public.accept_family_invitation(invite.code) is not null
    or current_setting('response.status',true) is distinct from '409' then raise exception 'caregiver joined as elderly'; end if;

  perform set_config('request.jwt.claim.sub',prefix||'4',true);
  perform set_config('response.status','',true);
  if public.accept_family_invitation(revoked.code) is not null or current_setting('response.status') <> ''
    then raise exception 'revoked code'; end if;
  if public.preview_family_invitation(invite.code) is distinct from '{"family_name":"A","role":"elderly"}'::jsonb
    then raise exception 'preview data'; end if;
  if exists (select from public.list_my_families()) then raise exception 'preview joined'; end if;
  if public.accept_family_invitation(invite.code) is distinct from a then raise exception 'eligible join'; end if;
  select member_id into strict m from public.list_my_families() where family_id=a and role='elderly';
  perform set_config('test.elderly_member',m::text,true);
  perform set_config('test.family',a::text,true);
  begin
    perform public.create_family('Denied');
    raise exception 'elderly created family';
  exception when exclusion_violation then null; end;
  begin
    perform public.list_unprofiled_elderly(a);
    raise exception 'non-owner listed';
  exception when insufficient_privilege then null; end;
  if public.accept_family_invitation(other.code) is not null
    or current_setting('response.status') <> '409' then raise exception 'second elderly family'; end if;
  perform set_config('request.jwt.claim.sub',prefix||'2',true);
  begin
    perform public.list_unprofiled_elderly(a);
    raise exception 'cross-family access';
  exception when insufficient_privilege then null; end;
  select * into strict helper from public.create_family_invitation(b,'caregiver');
  perform set_config('request.jwt.claim.sub',prefix||'4',true);
  perform set_config('response.status','',true);
  if public.accept_family_invitation(helper.code) is not null
    or current_setting('response.status') <> '409' then raise exception 'elderly joined as caregiver'; end if;

  perform set_config('request.jwt.claim.sub',prefix||'5',true);
  perform set_config('response.status','',true);
  if public.accept_family_invitation(invite.code) is not null or current_setting('response.status') <> ''
    then raise exception 'reused invitation'; end if;
  if public.accept_family_invitation(other.code) is distinct from b then raise exception 'code consumed on rejection'; end if;
  perform set_config('request.jwt.claim.sub',prefix||'1',true);
  begin
    perform public.change_member_role(a,m,'caregiver');
    raise exception 'direct role change';
  exception when check_violation then null; end;
  if (select count(*) from public.list_unprofiled_elderly(a) where member_id=m) <> 1
    then raise exception 'missing elderly'; end if;
end;
$$;
reset role;
select pass('Both roles, eligibility, one use, preview, owner and family scope');

do $$
declare
  a uuid := current_setting('test.family')::uuid;
  m uuid := current_setting('test.elderly_member')::uuid;
  u uuid := '31000000-0000-4000-8000-000000000004';
  fresh record;
  departed timestamptz;
  boundary_code text;
  owner_member uuid;
begin
  if exists (select from public.elderly_profiles where user_id=u)
    then raise exception 'unexpected identity'; end if;
  if (select attempts from fam_private.invite_attempts where user_id=u) is distinct from 5
    then raise exception 'attempts refunded'; end if;
  insert into public.elderly_profiles(user_id) values(u);
  insert into public.elderly_family_profiles(family_id,member_id,profile_id,full_name)
    values(a,m,u,'D');
  if exists (select from public.list_unprofiled_elderly(a)) then raise exception 'already profiled'; end if;
  perform public.remove_family_member(a,m);
  select left_at into strict departed from public.family_members where id=m and left_at is not null;
  owner_member := fam_private.lock_member(a,true);
  -- Insert an unused fixture at the exact boundary. Invitation timestamps are immutable.
  for n in 0..999999 loop
    boundary_code := lpad(n::text,6,'0');
    insert into public.family_invitations
      (family_id,invited_by_member_id,invited_role,code_hash,created_at,expires_at,updated_at)
    values (a,owner_member,'elderly',fam_private.invite_hash(boundary_code),
      departed,departed + interval '24 hours',departed)
    on conflict (code_hash) do nothing;
    exit when found;
    if n=999999 then raise exception 'boundary fixture unavailable'; end if;
  end loop;
  perform set_config('request.jwt.claim.sub',u::text,true);
  if public.accept_family_invitation(boundary_code) is not null then
    raise exception 'rejoin accepted at departure timestamp';
  end if;
  perform set_config('request.jwt.claim.sub','31000000-0000-4000-8000-000000000001',true);

  -- Keep the real creation RPC. Advance only if the clock still reads the same tick.
  while clock_timestamp() <= departed loop
    perform pg_sleep(0.001);
  end loop;
  select * into strict fresh from public.create_family_invitation(a,'elderly');
  if not exists (select from public.family_invitations
    where id=fresh.invitation_id and created_at > departed) then raise exception 'rejoin timestamp'; end if;
  perform set_config('request.jwt.claim.sub',u::text,true);
  if public.accept_family_invitation(fresh.code) is distinct from a then raise exception 'rejoin'; end if;
  perform set_config('request.jwt.claim.sub','31000000-0000-4000-8000-000000000001',true);
  if (select count(*) from public.list_unprofiled_elderly(a) where member_id <> m) <> 1
    then raise exception 'old profile hid new membership'; end if;
end;
$$;
select pass('Attempts retained, no automatic profiles, new membership distinct from old profile');
select ok(not has_function_privilege('anon','public.list_unprofiled_elderly(uuid)','execute'), 'No anon access');
select * from finish();
rollback;
