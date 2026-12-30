begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

-- Isolated identities. Supabase Auth normally supplies the JWT subject.
insert into auth.users (id, raw_user_meta_data) values
  ('10000000-0000-4000-8000-000000000001', '{"full_name":"A"}'),
  ('10000000-0000-4000-8000-000000000002', '{"full_name":"B","role":"owner"}'),
  ('10000000-0000-4000-8000-000000000003', '{"full_name":"C"}'),
  ('10000000-0000-4000-8000-000000000004', '{"full_name":"D"}'),
  ('10000000-0000-4000-8000-000000000005', '{"full_name":"E"}');

create temp table ctx (a uuid, b uuid, owner_a uuid, member_b uuid, member_c uuid);
grant select on ctx to authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
do $$
declare
  a_id uuid;
  b_id uuid;
  mb uuid;
  mc uuid;
begin
  a_id := public.create_family('Alpha');
  b_id := public.create_family('Beta');
  insert into public.family_members(family_id, user_id, role)
    values (a_id, '10000000-0000-4000-8000-000000000002', 'caregiver') returning id into mb;
  insert into public.family_members(family_id, user_id, role)
    values (a_id, '10000000-0000-4000-8000-000000000003', 'elderly') returning id into mc;
  insert into ctx select a_id, b_id, id, mb, mc from public.family_members
    where family_id = a_id and role = 'owner';
end;
$$;
select ok((select count(*) = 1 from ctx), 'Creator becomes owner');
select ok(not has_function_privilege('anon', p.oid, 'execute'), 'anon denied ' || p.proname)
from pg_proc p where p.pronamespace = 'public'::regnamespace and p.proname in
  ('create_family','list_my_families','list_family_members','create_family_invitation',
   'preview_family_invitation','accept_family_invitation','revoke_family_invitation',
   'change_member_role','remove_family_member','transfer_family_ownership','leave_family','dissolve_family');

set local role anon;
do $$
begin
  begin
    perform public.create_family('Forbidden');
    raise exception 'anon created a family';
  exception when insufficient_privilege then null; end;
  begin
    perform id from public.families;
    raise exception 'anon read families';
  exception when insufficient_privilege then null; end;
end;
$$;
reset role;
set local role authenticated;
do $$
declare
  x record;
begin
  select * into strict x from ctx;
  if (select count(*) from public.list_my_families()) <> 2 then raise exception 'multiple families'; end if;
  begin
    perform public.create_family_invitation(x.a, 'owner');
    raise exception 'invited owner';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.transfer_family_ownership(x.a, x.member_c);
    raise exception 'elderly became owner';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.change_member_role(x.a, x.member_b, 'owner');
    raise exception 'role escalation';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.leave_family(x.a);
    raise exception 'owner left active family';
  exception when insufficient_privilege then null; end;
  begin
    perform public.remove_family_member(x.b, x.member_b);
    raise exception 'cross-family removal';
  exception when invalid_parameter_value then null; end;

  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000002',true);
  if (select count(*) from public.list_my_families()) <> 1
     or exists (select id from public.families where id = x.b)
     or exists (select id from public.family_members where family_id = x.b)
     or exists (select 1 from public.list_family_members(x.b)) then
    raise exception 'read outside family';
  end if;
  if not exists (select 1 from public.list_family_members(x.a)
    where full_name = 'B' and role = 'caregiver') then raise exception 'trusted role metadata'; end if;
  if (select count(id) from public.family_members where family_id = x.a) <> 3
    or not exists (select id from public.families where id = x.a) then
    raise exception 'member cannot read own family';
  end if;
  begin
    perform user_id from public.family_members;
    raise exception 'auth identifier exposed';
  exception when insufficient_privilege then null; end;
  begin
    update public.family_members set role = 'owner' where id = x.member_b;
    raise exception 'direct write';
  exception when insufficient_privilege then null; end;
  begin
    perform code_hash from public.family_invitations;
    raise exception 'hash exposed';
  exception when insufficient_privilege then null; end;
  begin
    perform public.create_family_invitation(x.a, 'caregiver');
    raise exception 'non-owner issued code';
  exception when insufficient_privilege then null; end;
  begin
    perform public.dissolve_family(x.b);
    raise exception 'outsider dissolved family';
  exception when insufficient_privilege then null; end;
  begin
    perform public.change_member_role(x.a, x.member_c, 'caregiver');
    raise exception 'non-owner changed role';
  exception when insufficient_privilege then null; end;
end;
$$;
reset role;
select pass('RLS, direct access, role spoofing and cross-family RPCs');

-- Both entry points charge malformed guesses too. Never print an invitation code.
set local role authenticated;
do $$
begin
  for n in 1..5 loop
    if public.preview_family_invitation('bad') is not null then raise exception 'invalid preview'; end if;
    if public.accept_family_invitation('bad') is not null then raise exception 'invalid acceptance'; end if;
  end loop;
  begin
    perform public.preview_family_invitation('bad');
    raise exception 'preview limit missing';
  exception when sqlstate 'PT429' then null; end;
  begin
    perform public.accept_family_invitation('bad');
    raise exception 'accept limit missing';
  exception when sqlstate 'PT429' then null; end;
end;
$$;
reset role;
select pass('Preview and acceptance share one server-side limit');

-- Local Supabase only. Provision a fresh random Vault secret if missing, rolled back below.
do $$
begin
  if not exists (select from vault.decrypted_secrets where name = 'carenest_family_invite_hmac_v1') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32),'hex'), 'carenest_family_invite_hmac_v1');
  end if;
end;
$$;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
set local role authenticated;
do $$
declare
  x record;
  invitation record;
  revoked record;
  fresh record;
  u text := '10000000-0000-4000-8000-000000000005';
  owner_id text := auth.uid()::text;
  joined uuid;
begin
  select * into strict x from ctx;
  select * into strict invitation from public.create_family_invitation(x.b,'caregiver');
  if invitation.code is null or invitation.code !~ '^[0-9]{6}$' then raise exception 'code format'; end if;
  select * into strict revoked from public.create_family_invitation(x.b,'caregiver');
  perform public.revoke_family_invitation(x.b, revoked.invitation_id);
  perform set_config('request.jwt.claim.sub',u,true);
  begin
    perform public.revoke_family_invitation(x.b, invitation.invitation_id);
    raise exception 'outsider revoked invitation';
  exception when insufficient_privilege then null; end;
  if public.preview_family_invitation(revoked.code) is not null
     or public.accept_family_invitation(revoked.code) is not null then raise exception 'revoked code'; end if;
  if public.preview_family_invitation(invitation.code) is distinct from
      '{"family_name":"Beta","role":"caregiver"}'::jsonb then raise exception 'preview contract'; end if;
  if public.accept_family_invitation(invitation.code) is distinct from x.b then raise exception 'join'; end if;
  select member_id into strict joined from public.list_my_families() where family_id = x.b;
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000004',true);
  if public.accept_family_invitation(invitation.code) is not null then raise exception 'reused'; end if;
  perform set_config('request.jwt.claim.sub',owner_id,true);
  perform public.remove_family_member(x.b, joined);
  select * into strict fresh from public.create_family_invitation(x.b,'caregiver');
  perform set_config('request.jwt.claim.sub',u,true);
  if exists (select 1 from public.list_family_members(x.b)) then raise exception 'removed still reads'; end if;
  if public.accept_family_invitation(fresh.code) is distinct from x.b then raise exception 'rejoin'; end if;
  perform public.leave_family(x.b);
end;
$$;
reset role;

-- Backdate an invitation as a privileged fixture without modifying existing rows.
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000004';
do $$
declare
  digits text;
  x record;
begin
  select * into strict x from ctx;
  select '0' || lpad(n::text,5,'0') into strict digits from generate_series(0,99999) n
    where not exists (select from public.family_invitations i
      where i.code_hash = fam_private.invite_hash('0' || lpad(n::text,5,'0')))
    limit 1;
  if public.preview_family_invitation(digits) is not null or public.accept_family_invitation(digits) is not null
    then raise exception 'unknown six-digit code'; end if;
  insert into public.family_invitations(family_id, invited_by_member_id, invited_role,
    code_hash, created_at, expires_at)
  values (x.a, x.owner_a, 'caregiver', fam_private.invite_hash(digits),
    now() - interval '25 hours', now() - interval '1 hour');
  if public.preview_family_invitation(digits) is not null or public.accept_family_invitation(digits) is not null
    then raise exception 'expired code'; end if;
end;
$$;
select pass('Vault-backed invitation, revocation, one-use, expiry, removal and rejoin');

set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000001';
set local role authenticated;
do $$
declare x record;
begin
  select * into strict x from ctx;
  begin
    perform public.change_member_role(x.a, x.member_c, 'caregiver');
    raise exception 'elderly changed role without leaving';
  exception when check_violation then null; end;
  perform public.remove_family_member(x.a, x.member_c);
  perform public.transfer_family_ownership(x.a, x.member_b);
  if not exists (select from public.list_my_families() where family_id = x.a and role = 'caregiver')
    then raise exception 'previous owner'; end if;
  begin
    perform public.dissolve_family(x.a);
    raise exception 'old owner kept rights';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000003',true);
  if exists (select id from public.families where id = x.a) or exists (select from public.list_family_members(x.a))
    then raise exception 'removed member kept rights'; end if;
end;
$$;
reset role;
set constraints all immediate;
select is((select count(*) from public.family_members,ctx where family_id = a and left_at is null
  and role = 'owner' and id = member_b), 1::bigint, 'One active owner after transfer');

set local role authenticated;
set local request.jwt.claim.sub = '10000000-0000-4000-8000-000000000002';
do $$
begin
  perform public.dissolve_family((select a from ctx));
  if exists (select from public.list_my_families()) or exists (select id from public.families)
    then raise exception 'dissolved family visible'; end if;
end;
$$;
reset role;
select pass('Dissolution ends access');
select * from finish();
rollback;
