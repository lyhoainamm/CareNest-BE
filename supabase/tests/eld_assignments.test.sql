-- Local Supabase only. Fixture users, memberships and assignments roll back.
begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

-- Fixtures
insert into auth.users(id)
select ('33000000-0000-4000-8000-00000000000'||n)::uuid from generate_series(1,7) n;
set local request.jwt.claim.sub='33000000-0000-4000-8000-000000000001';
do $$
declare
  prefix constant text := '33000000-0000-4000-8000-00000000000';
  a uuid := public.create_family('A');
  b uuid := public.create_family('B');
  m uuid;
  p uuid;
begin
  perform set_config('test.a',a::text,true);
  perform set_config('test.b',b::text,true);
  for n in 2..6 loop
    insert into public.family_members(family_id,user_id,role)
      values(case when n=6 then b else a end,(prefix||n)::uuid,
        case when n<=3 then 'elderly' else 'caregiver' end) returning id into m;
    perform set_config('test.m'||n,m::text,true);
    if n<=3 then
      p := public.create_elderly_profile(a,m,'{"full_name":"E","birth_date":"1990-02-01","gender":"X"}');
      perform set_config('test.p'||n,p::text,true);
    end if;
  end loop;

end;
$$;

set local role authenticated;
do $$
declare
  prefix constant text := '33000000-0000-4000-8000-00000000000';
  a uuid := current_setting('test.a')::uuid;
  b uuid := current_setting('test.b')::uuid;
  p uuid := current_setting('test.p2')::uuid;
  q uuid := current_setting('test.p3')::uuid;
  m uuid := current_setting('test.m5')::uuid;
  g uuid := current_setting('test.m4')::uuid;
  x uuid;
  target uuid;
begin
  x := public.assign_caregiver(a,p,g);
  perform public.assign_caregiver(a,q,m);
  begin
    perform public.assign_caregiver(a,p,g);
    raise exception 'duplicate';
  exception when unique_violation then null; end;
  foreach target in array array[current_setting('test.m6')::uuid,current_setting('test.m2')::uuid] loop
    begin
      perform public.assign_caregiver(a,p,target);
      raise exception 'invalid caregiver';
    exception when insufficient_privilege then null; end;
  end loop;
  for n in 1..7 loop
    perform set_config('request.jwt.claim.sub',prefix||n,true);
    if (select count(*) from public.list_care_assignments(a)) <>
      (case when n=1 then 2 when n<=5 then 1 else 0 end)
      or (public.get_elderly_details(a,p) is not null) <> (n in (1,2,4))
      then raise exception 'scope %',n; end if;
    if n=1 then continue; end if;
    begin
      perform public.assign_caregiver(a,q,g);
      raise exception 'unauthorized assignment';
    exception when insufficient_privilege then null; end;
    begin
      perform public.revoke_care_assignment(a,x);
      raise exception 'unauthorized revoke';
    exception when insufficient_privilege then null; end;
    begin
      update public.care_assignments set revoked_at=now();
      raise exception 'direct write';
    exception when insufficient_privilege then null; end;
  end loop;
  perform set_config('request.jwt.claim.sub',prefix||'1',true);
  begin
    perform public.revoke_care_assignment(b,x);
    raise exception 'wrong family';
  exception when insufficient_privilege then null; end;
  perform public.revoke_care_assignment(a,x);
  perform set_config('request.jwt.claim.sub',prefix||'4',true);
  if public.get_elderly_profile(a,p) is not null or public.get_elderly_details(a,p) is not null
    or exists(select from public.list_care_assignments(a)) then raise exception 'revocation'; end if;
  perform set_config('request.jwt.claim.sub',prefix||'1',true);
  perform public.assign_caregiver(a,p,g);
  begin
    perform public.remove_family_member(a,g);
    perform set_config('request.jwt.claim.sub',prefix||'4',true);
    if exists(select from public.list_care_assignments(a)) or public.get_elderly_details(a,p) is not null
      then raise exception 'removed'; end if;
    raise sqlstate 'ZZ001';
  exception when sqlstate 'ZZ001' then null; end;
  perform public.transfer_family_ownership(a,g);
  begin
    perform public.assign_caregiver(a,p,m);
    raise exception 'old owner';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',prefix||'4',true);
  perform public.assign_caregiver(a,p,m);
  perform set_config('request.jwt.claim.sub',prefix||'5',true);
  perform public.leave_family(a);
  if exists(select from public.list_care_assignments(a)) or public.get_elderly_profile(a,p) is not null
    then raise exception 'left'; end if;
  perform set_config('request.jwt.claim.sub',prefix||'4',true);
  if exists(select from public.list_care_assignments(a) where revoked_at is null)
    then raise exception 'stale assignment'; end if;
  perform public.dissolve_family(a);
  if exists(select from public.list_care_assignments(a)) or public.get_elderly_details(a,p) is not null
    then raise exception 'dissolved'; end if;
end;
$$;
reset role;
set constraints all immediate;
select pass('ELD.3D.1 assignment lifecycle and access');
select * from finish();
rollback;
