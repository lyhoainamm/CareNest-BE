-- Force the deferred checks BEFORE resetting authenticated. Keep fixtures rollback-only.
begin;
create extension if not exists pgtap with schema extensions;
select plan(5);

insert into auth.users (id) values
  ('20000000-0000-4000-8000-000000000001'),
  ('20000000-0000-4000-8000-000000000002');

set local role authenticated;
set local request.jwt.claim.sub = '20000000-0000-4000-8000-000000000001';
do $$
begin
  perform set_config('test.family_a', public.create_family('Owner check A')::text, true);
end;
$$;
set constraints all immediate;
set constraints all deferred;
reset role;
select pass('Creator can flush deferred trigger as authenticated');

insert into public.family_members(family_id, user_id, role)
values (current_setting('test.family_a')::uuid, '20000000-0000-4000-8000-000000000002', 'caregiver');

set local role authenticated;
set local request.jwt.claim.sub = '20000000-0000-4000-8000-000000000002';
do $$
begin
  perform set_config('test.family_b', public.create_family('Owner check B')::text, true);
end;
$$;
set constraints all immediate;
set constraints all deferred;
set local request.jwt.claim.sub = '20000000-0000-4000-8000-000000000001';
do $$
declare
  a uuid := current_setting('test.family_a')::uuid;
  b uuid := current_setting('test.family_b')::uuid;
  target uuid;
begin
  select member_id into strict target from public.list_family_members(a) where role = 'caregiver';
  if exists (select id from public.families where id = b)
     or exists (select from public.list_family_members(b)) then raise exception 'cross-family read'; end if;
  begin
    perform public.transfer_family_ownership(b, target);
    raise exception 'cross-family transfer';
  exception when insufficient_privilege then null; end;
  perform public.transfer_family_ownership(a, target);
end;
$$;
set constraints all immediate;
reset role;
select pass('Transfer succeeds as authenticated and cross-family access fails');
select is((select count(*) from public.family_members
  where family_id = current_setting('test.family_a')::uuid and left_at is null and role = 'owner'
    and user_id = '20000000-0000-4000-8000-000000000002'), 1::bigint, 'Caregiver is the sole owner');
select throws_ok(
  $sql$update public.family_members set role = 'caregiver'
       where family_id = current_setting('test.family_a')::uuid and role = 'owner'$sql$,
  '23514', 'Active family requires an owner', 'Cannot lose last owner');
select ok((select p.prosecdef and p.proowner = 'postgres'::regrole
  and not has_function_privilege('authenticated', p.oid, 'execute')
  and not has_function_privilege('anon', p.oid, 'execute')
  from pg_proc p where p.oid = 'public.fam_require_owner()'::regprocedure),
  'Only trusted trigger context can perform the owner check');
select * from finish();
rollback;
