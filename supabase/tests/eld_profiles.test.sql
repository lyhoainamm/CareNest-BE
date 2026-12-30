begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

-- Membership fixtures only. All profile actions use the authenticated role.
insert into auth.users(id)
select ('32000000-0000-4000-8000-00000000000'||n)::uuid from generate_series(1,6) n;
set local request.jwt.claim.sub = '32000000-0000-4000-8000-000000000001';
do $$
declare
  a uuid := public.create_family('A');
  b uuid := public.create_family('B');
  m uuid;
begin
  perform set_config('test.a',a::text,true);
  perform set_config('test.b',b::text,true);
  for n in 2..5 loop
    insert into public.family_members(family_id,user_id,role)
    values(case when n=5 then b else a end,
      ('32000000-0000-4000-8000-00000000000'||n)::uuid,
      case when n=4 then 'caregiver' else 'elderly' end) returning id into m;
    perform set_config('test.m'||n,m::text,true);
  end loop;
end;
$$;

set local role authenticated;
do $$
declare
  a uuid := current_setting('test.a')::uuid;
  b uuid := current_setting('test.b')::uuid;
  m uuid := current_setting('test.m2')::uuid;
  p uuid;
  item jsonb;
  bad jsonb;
  valid jsonb := '{"full_name":"A","birth_date":"2000-02-29","gender":"X","phone":"0123","height_cm":165}';
begin
  begin
    perform public.create_elderly_profile(b,m,valid);
    raise exception 'wrong family';
  exception when insufficient_privilege then null; end;
  begin
    perform public.create_elderly_profile(a,current_setting('test.m4')::uuid,valid);
    raise exception 'caregiver profile';
  exception when insufficient_privilege then null; end;
  foreach bad in array array['{}'::jsonb, valid-'gender',valid-'full_name',valid-'birth_date',
    valid||'{"full_name":"   "}',valid||'{"birth_date":"2023-02-29"}',
    valid||jsonb_build_object('birth_date',current_date+1),valid||'{"weight_kg":0}',
    valid||'{"gender":123}',valid||'{"user_id":null}'] loop
    begin
      perform public.create_elderly_profile(a,m,bad);
      raise exception 'accepted invalid data';
    exception when invalid_parameter_value then null; end;
  end loop;
  p := public.create_elderly_profile(a,m,valid);
  perform set_config('test.profile',p::text,true);
  perform public.create_elderly_profile(a,current_setting('test.m3')::uuid,
    valid||jsonb_build_object('birth_date',current_date));
  if exists(select from public.list_unprofiled_elderly(a))
     or (select count(*) from public.list_elderly_profiles(a)) <> 2 then raise exception 'owner list'; end if;
  begin
    perform public.create_elderly_profile(a,m,valid);
    raise exception 'duplicate profile';
  exception when unique_violation then null; end;
  foreach bad in array array['{"member_id":null}'::jsonb,'{"family_id":null}','{"profile_id":null}',
    '{"updated_by":null}','{"archived_at":null}','{"gender":null}','{"height_cm":-1}'] loop
    begin
      perform public.update_elderly_profile(a,p,bad);
      raise exception 'invalid update';
    exception when invalid_parameter_value then null; end;
  end loop;
  perform public.update_elderly_profile(a,p,'{"weight_kg":52,"phone":null}');
  item := public.get_elderly_profile(a,p);
  if item is null or item->>'phone' is not null or (item->>'height_cm')::numeric is distinct from 165
    or (item->>'weight_kg')::numeric is distinct from 52 or item ?| array['user_id','profile_id','created_by']
    or public.get_elderly_profile(b,p) is not null then raise exception 'projection or patch'; end if;
  begin
    update public.elderly_family_profiles set phone=null where id=p;
    raise exception 'direct write';
  exception when insufficient_privilege then null; end;
  begin
    perform id from public.elderly_family_profiles;
    raise exception 'direct read';
  exception when insufficient_privilege then null; end;
end;
$$;
reset role;
select pass('Owner CRUD, validation, identity protection, RLS and partial updates');

-- Test-only assignment. No assignment endpoint is added.
insert into public.care_assignments(family_id,family_profile_id,caregiver_member_id,assigned_by_member_id)
select family_id,current_setting('test.profile')::uuid,current_setting('test.m4')::uuid,id
from public.family_members where family_id=current_setting('test.a')::uuid and role='owner';

set local role authenticated;
do $$
declare
  prefix constant text := '32000000-0000-4000-8000-00000000000';
  a uuid := current_setting('test.a')::uuid;
  p uuid := current_setting('test.profile')::uuid;
  m uuid := current_setting('test.m2')::uuid;
begin
  for n in 2..6 loop
    perform set_config('request.jwt.claim.sub',prefix||n,true);
    if (public.get_elderly_profile(a,p) is not null) <> (n in (2,4))
      or (select count(*) from public.list_elderly_profiles(a)) <> (case when n<5 then 1 else 0 end)
      then raise exception 'member scope'; end if;
    begin
      perform public.update_elderly_profile(a,p,'{"full_name":"Denied"}');
      raise exception 'non-owner write';
    exception when insufficient_privilege then null; end;
    begin
      perform public.archive_elderly_profile(a,p);
      raise exception 'non-owner archive';
    exception when insufficient_privilege then null; end;
  end loop;
  perform set_config('request.jwt.claim.sub',prefix||'1',true);
  perform public.archive_elderly_profile(a,p);
  if public.get_elderly_profile(a,p)->>'archived_at' is null
    or exists(select from public.list_unprofiled_elderly(a)) then raise exception 'archived visibility'; end if;
  begin
    perform public.create_elderly_profile(a,m,'{"full_name":"A","birth_date":"2001-01-01","gender":"X"}');
    raise exception 'recreated archive';
  exception when unique_violation then null; end;
  perform set_config('request.jwt.claim.sub',prefix||'2',true);
  if public.get_elderly_profile(a,p) is not null then raise exception 'archived self read'; end if;
  perform set_config('request.jwt.claim.sub',prefix||'1',true);
  perform public.restore_elderly_profile(a,p);
  perform set_config('request.jwt.claim.sub',prefix||'4',true);
  if exists(select from public.list_elderly_profiles(a)) then raise exception 'revoked assignment'; end if;
  perform set_config('request.jwt.claim.sub',prefix||'1',true);
  perform public.transfer_family_ownership(a,current_setting('test.m4')::uuid);
  if public.get_elderly_profile(a,p) is not null then raise exception 'previous owner'; end if;
  perform set_config('request.jwt.claim.sub',prefix||'4',true);
  perform public.update_elderly_profile(a,p,'{"address":"New"}');
  perform public.remove_family_member(a,m);
  if public.get_elderly_profile(a,p) is not null then raise exception 'departed profile read'; end if;
  begin
    perform public.restore_elderly_profile(a,p);
    raise exception 'restored departed membership';
  exception when insufficient_privilege then null; end;
end;
$$;
reset role;
-- Rejoin the same family under a different membership, with the same Auth identity.
insert into public.family_members(family_id,user_id,role)
values(current_setting('test.a')::uuid,'32000000-0000-4000-8000-000000000002','elderly');
set local role authenticated;
do $$
declare
  a uuid := current_setting('test.a')::uuid;
  old_id uuid := current_setting('test.profile')::uuid;
  m uuid;
  fresh uuid;
begin
  select member_id into strict m from public.list_unprofiled_elderly(a);
  if public.get_elderly_profile(a,old_id) is not null then raise exception 'previous record exposed'; end if;
  begin
    perform public.restore_elderly_profile(a,old_id);
    raise exception 'restored another membership';
  exception when insufficient_privilege then null; end;
  fresh := public.create_elderly_profile(a,m,'{"full_name":"New","birth_date":"2000-02-29","gender":"X"}');
  if fresh = old_id or public.get_elderly_profile(a,fresh)->>'address' is not null
    then raise exception 'profile data copied'; end if;
  perform set_config('request.jwt.claim.sub','32000000-0000-4000-8000-000000000002',true);
  if public.get_elderly_profile(a,old_id) is not null or public.get_elderly_profile(a,fresh) is null
    then raise exception 'elderly rejoin access'; end if;
  perform public.leave_family(a);
  if public.get_elderly_profile(a,fresh) is not null then raise exception 'access after leaving'; end if;
  perform set_config('request.jwt.claim.sub','32000000-0000-4000-8000-000000000004',true);
  perform public.dissolve_family(a);
  if exists(select from public.list_elderly_profiles(a)) then raise exception 'dissolved'; end if;
end;
$$;
reset role;
do $$
begin
  if not exists (select from public.elderly_family_profiles
    where id=current_setting('test.profile')::uuid
      and created_by='32000000-0000-4000-8000-000000000001'
      and updated_by='32000000-0000-4000-8000-000000000004'
      and updated_at >= created_at and archived_at is not null and address='New')
    then raise exception 'audit history'; end if;
end;
$$;
set constraints all immediate;
select pass('Own and assigned reads, archives, revocation, transfer, departure and dissolution');
select ok(not has_function_privilege('anon',p.oid,'execute') and p.prosecdef and p.proconfig is not null,
  p.proname || ' restricted') from pg_proc p where p.pronamespace='public'::regnamespace
  and p.proname in ('create_elderly_profile','list_elderly_profiles','get_elderly_profile',
    'update_elderly_profile','archive_elderly_profile','restore_elderly_profile');
select * from finish();
rollback;
