-- Local fixtures only. All decisions and health data roll back.
begin;
create extension if not exists pgtap with schema extensions;
select no_plan();
-- Fixtures
insert into auth.users(id) select ('35000000-0000-4000-8000-00000000000'||n)::uuid
from generate_series(1,5) n;
set local request.jwt.claim.sub='35000000-0000-4000-8000-000000000001';

do $$
declare
  a uuid := public.create_family('Source');
  b uuid := public.create_family('Target');
  u uuid := '35000000-0000-4000-8000-000000000002';
  m uuid; p uuid; g uuid;
begin
  insert into public.family_members(family_id,user_id,role) values(a,u,'elderly') returning id into m;
  p := public.create_elderly_profile(a,m,'{"full_name":"Test","birth_date":"1950-01-01","gender":"X",
    "address":"omit","phone":"01234","blood_type":"A","height_cm":160,"weight_kg":55,"health_notes":"keep"}');
  update public.elderly_family_profiles set photo_path='omit' where id=p;
  insert into public.elderly_conditions(family_profile_id,name,notes,archived_at)
    values(p,'condition','keep',null),(p,'hidden',null,now());
  insert into public.elderly_allergies(family_profile_id,name,notes,archived_at)
    values(p,'allergy','keep',null),(p,'hidden',null,now());
  perform public.save_emergency_contact(a,p,'{"full_name":"Test","relationship":"X","phone":"01234"}');
  perform public.remove_family_member(a,m);
  insert into public.family_members(family_id,user_id,role) values(b,u,'elderly') returning id into m;
  insert into public.family_members(family_id,user_id,role)
    values(b,'35000000-0000-4000-8000-000000000003','caregiver') returning id into g;
  insert into public.family_members(family_id,user_id,role)
    values(b,'35000000-0000-4000-8000-000000000004','elderly');
  perform set_config('test.a',a::text,true);
  perform set_config('test.b',b::text,true);
  perform set_config('test.m',m::text,true);
  perform set_config('test.g',g::text,true);
  perform set_config('test.p',p::text,true);
end;
$$;
create function pg_temp.fail_copy() returns trigger language plpgsql as $$
begin raise exception 'injected' using errcode='ZX001'; end;
$$;
create trigger fail_copy before insert on public.elderly_allergies for each row
  when (current_setting('test.fail',true)='yes') execute function pg_temp.fail_copy();

-- Independent subtransactions: an old decision must not be replayable.
do $$
declare
  b uuid := current_setting('test.b')::uuid;
  version text;
  during_approval text;
  c uuid;
begin
  perform set_config('request.jwt.claim.sub','35000000-0000-4000-8000-000000000002',true);
  for n in 1..2 loop
    begin
      version := public.preview_elderly_transfer(b)->>'version';
      c := public.decide_elderly_transfer(b,version,n=1);
      if n=1 then
        during_approval := public.preview_elderly_transfer(b)->>'version';
        perform public.revoke_elderly_transfer(b,c);
        begin
          perform public.decide_elderly_transfer(b,during_approval,true);
          raise exception 'replayed preview from active approval';
        exception when insufficient_privilege then null; end;
      end if;
      begin
        perform public.decide_elderly_transfer(b,version,true);
        raise exception 'replay after decision %',n;
      exception when insufficient_privilege then null; end;
      raise sqlstate 'ZZ001';
    exception when sqlstate 'ZZ001' then null; end;
  end loop;
  perform set_config('request.jwt.claim.sub','35000000-0000-4000-8000-000000000001',true);
end;
$$;

-- Fixture clock runs after eld_guard; only the isolated time cases use it.
create function pg_temp.fixture_clock() returns trigger language plpgsql as $$
begin
  new.created_at := timestamptz '2020-01-01 00:00:00+00';
  return new;
end;
$$;
create trigger zz_fixture_clock before insert on public.elderly_family_profiles
  for each row when (new.full_name in ('Earlier','Later')) execute function pg_temp.fixture_clock();

do $$
declare
  a uuid := current_setting('test.a')::uuid;
  b uuid := current_setting('test.b')::uuid;
  u uuid := '35000000-0000-4000-8000-000000000005';
  m uuid;
  v jsonb;
begin
  for n in 1..2 loop
    begin
      for i in 1..2 loop
        insert into public.family_members(family_id,user_id,role,created_at)
          values(a,u,'elderly','2020-01-01') returning id into m;
        perform public.create_elderly_profile(a,m,jsonb_build_object(
          'full_name',case when i=1 then 'Earlier' else 'Later' end,
          'birth_date','1950-01-01','gender','X'));
        update public.family_members set left_at=timestamptz '2020-01-02 00:00:00+00'
          + case when i=2 and n=1 then interval '1 second' else interval '0 seconds' end where id=m;
      end loop;
      insert into public.family_members(family_id,user_id,role) values(b,u,'elderly') returning id into m;
      perform set_config('request.jwt.claim.sub',u::text,true);
      v := public.preview_elderly_transfer(b);
      if n=1 and v->>'full_name' is distinct from 'Later' then raise exception 'wrong latest'; end if;
      if n=2 and v is not null then raise exception 'ambiguous history'; end if;
      if n=2 then
        begin
          perform public.decide_elderly_transfer(b,null,true);
          raise exception 'ambiguous decision';
        exception when insufficient_privilege then null; end;
      end if;
      raise sqlstate 'ZZ001';
    exception when sqlstate 'ZZ001' then null; end;
  end loop;
end;
$$;

set local role authenticated;
do $$
declare
  prefix constant text := '35000000-0000-4000-8000-00000000000';
  a uuid := current_setting('test.a')::uuid;
  b uuid := current_setting('test.b')::uuid;
  m uuid := current_setting('test.m')::uuid;
  g uuid := current_setting('test.g')::uuid;
  v jsonb; c uuid;
  blank jsonb := '{"full_name":"New","birth_date":"1960-01-01","gender":"X"}';
begin
  perform set_config('request.jwt.claim.sub',prefix||'4',true);
  if public.preview_elderly_transfer(b) is not null then raise exception 'wrong source'; end if;
  perform set_config('request.jwt.claim.sub',prefix||'1',true);
  if public.pending_elderly_transfer(b,m) is not null then raise exception 'before consent'; end if;
  begin
    perform public.accept_elderly_transfer(b,m,gen_random_uuid());
    raise exception 'no consent';
  exception when insufficient_privilege then null; end;
  begin
    perform public.create_elderly_profile(b,m,blank);
    perform set_config('request.jwt.claim.sub',prefix||'2',true);
    if public.preview_elderly_transfer(b) is not null then raise exception 'overwrite'; end if;
    raise sqlstate 'ZZ001';
  exception when sqlstate 'ZZ001' then null; end;
  perform set_config('request.jwt.claim.sub',prefix||'2',true);
  v := public.preview_elderly_transfer(b);
  if v is null or v::text like '%omit%' or v::text like '%hidden%' or v::text like '%'||a||'%'
    then raise exception 'unsafe preview'; end if;
  begin
    perform public.decide_elderly_transfer(b,'wrong',true);
    raise exception 'wrong version';
  exception when insufficient_privilege then null; end;
  c := public.decide_elderly_transfer(b,v->>'version',false);
  perform set_config('request.jwt.claim.sub',prefix||'1',true);
  if public.pending_elderly_transfer(b,m) is not null then raise exception 'declined'; end if;
  begin
    perform public.accept_elderly_transfer(b,m,c);
    raise exception 'used refusal';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',prefix||'2',true);
  v := public.preview_elderly_transfer(b);
  c := public.decide_elderly_transfer(b,v->>'version',true);
  if public.preview_elderly_transfer(b)->>'version' is not distinct from v->>'version'
    then raise exception 'approval reused version'; end if;
  begin
    perform public.decide_elderly_transfer(b,v->>'version',false);
    raise exception 'duplicate decision';
  exception when insufficient_privilege then null; end;
  perform public.revoke_elderly_transfer(b,c);
  perform set_config('request.jwt.claim.sub',prefix||'1',true);
  begin
    perform public.accept_elderly_transfer(b,m,c);
    raise exception 'used revoked';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',prefix||'2',true);
  v := public.preview_elderly_transfer(b);
  c := public.decide_elderly_transfer(b,v->>'version',true);
  perform set_config('test.version',v->>'version',true);
  for n in 1..5 loop
    if n=2 then continue; end if;
    perform set_config('request.jwt.claim.sub',prefix||n,true);
    begin
      perform public.decide_elderly_transfer(b,v->>'version',true);
      raise exception 'forged decision';
    exception when insufficient_privilege then null; end;
    begin
      perform public.revoke_elderly_transfer(b,c);
      raise exception 'forged revoke';
    exception when insufficient_privilege then null; end;
    if n=1 then continue; end if;
    if public.pending_elderly_transfer(b,m) is not null then raise exception 'owner status leaked'; end if;
    begin
      perform public.accept_elderly_transfer(b,m,c);
      raise exception 'non-owner';
    exception when insufficient_privilege then null; end;
  end loop;
  perform set_config('request.jwt.claim.sub',prefix||'1',true);
  begin
    perform public.accept_elderly_transfer(a,m,c);
    raise exception 'cross family';
  exception when insufficient_privilege then null; end;
  begin
    perform public.create_elderly_profile(b,m,blank);
    if public.pending_elderly_transfer(b,m) is not null then raise exception 'still pending'; end if;
    perform set_config('request.jwt.claim.sub',prefix||'2',true);
    begin
      perform public.decide_elderly_transfer(b,current_setting('test.version'),true);
      raise exception 'invalidated replay';
    exception when insufficient_privilege then null; end;
    raise sqlstate 'ZZ001';
  exception when sqlstate 'ZZ001' then null; end;
  perform public.transfer_family_ownership(b,g);
  begin
    perform public.accept_elderly_transfer(b,m,c);
    raise exception 'former owner';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',prefix||'3',true);
  begin
    perform set_config('test.fail','yes',true);
    perform public.accept_elderly_transfer(b,m,c);
    raise exception 'no rollback';
  exception when sqlstate 'ZX001' then null; end;
  if public.pending_elderly_transfer(b,m) is distinct from c then raise exception 'rollback lost'; end if;
  perform set_config('test.c',c::text,true);
end;
$$;
reset role;
do $$
declare
  prefix constant text := '35000000-0000-4000-8000-00000000000';
  a uuid := current_setting('test.a')::uuid;
  b uuid := current_setting('test.b')::uuid;
  m uuid := current_setting('test.m')::uuid;
  p uuid := current_setting('test.p')::uuid;
  c uuid := current_setting('test.c')::uuid;
  dest uuid; fresh uuid;
begin
  if exists(select from public.elderly_family_profiles where member_id=m) then raise exception 'partial copy'; end if;
  -- Simulate a stale version without modifying the source profile.
  begin
    update public.elderly_transfer_consents set data_version=repeat('0',64) where id=c;
    if public.pending_elderly_transfer(b,m) is not null then raise exception 'stale version visible'; end if;
    perform public.accept_elderly_transfer(b,m,c);
    raise exception 'stale version accepted';
  exception when insufficient_privilege then null; end;
  for n in 1..3 loop
    begin
      if n=1 then perform public.dissolve_family(b);
      elsif n=2 then perform public.remove_family_member(b,m);
      else
        perform set_config('request.jwt.claim.sub',prefix||'2',true);
        perform public.leave_family(b);
      end if;
      if not exists(select from public.elderly_transfer_consents where id=c and status='invalidated')
        then raise exception 'exit'; end if;
      insert into public.family_members(family_id,user_id,role)
        values(a,(prefix||'2')::uuid,'elderly') returning id into fresh;
      perform set_config('request.jwt.claim.sub',prefix||'1',true);
      if public.pending_elderly_transfer(a,fresh) is not null then raise exception 'reuse'; end if;
      perform set_config('request.jwt.claim.sub',prefix||'2',true);
      if public.preview_elderly_transfer(a) is null then raise exception 'return'; end if;
      begin
        perform public.decide_elderly_transfer(a,current_setting('test.version'),true);
        raise exception 'cross-membership replay';
      exception when insufficient_privilege then null; end;
      raise sqlstate 'ZZ001';
    exception when sqlstate 'ZZ001' then null; end;
  end loop;
  dest := public.accept_elderly_transfer(b,m,c);
  if not exists(select from public.elderly_transfer_consents where id=c and status='accepted'
    and accepted_by=auth.uid() and decided_by=(prefix||'2')::uuid and accepted_at is not null)
    then raise exception 'missing audit'; end if;
  perform set_config('request.jwt.claim.sub',prefix||'2',true);
  begin
    perform public.decide_elderly_transfer(b,current_setting('test.version'),true);
    raise exception 'accepted replay';
  exception when insufficient_privilege then null; end;
  begin
    perform public.revoke_elderly_transfer(b,c);
    raise exception 'revoked after receipt';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',prefix||'3',true);
  if not exists(select from public.elderly_family_profiles where id=dest and id<>p and member_id=m
    and profile_id=(prefix||'2')::uuid and phone is null and address is null and photo_path is null
    and full_name='Test' and birth_date='1950-01-01' and gender='X' and blood_type='A'
    and height_cm=160 and weight_kg=55 and health_notes='keep')
    or not exists(select from public.elderly_family_profiles where id=p and address='omit' and archived_at is not null)
    or exists(select from public.emergency_contacts where family_profile_id=dest)
    or exists(select from public.care_assignments where family_profile_id=dest)
    or (select count(*) from public.elderly_conditions where family_profile_id=dest)<>1
    or (select count(*) from public.elderly_allergies where family_profile_id=dest)<>1
    or not exists(select from public.elderly_conditions where family_profile_id=dest and name='condition' and notes='keep')
    or not exists(select from public.elderly_allergies where family_profile_id=dest and name='allergy' and notes='keep')
    then raise exception 'copy scope'; end if;
  begin
    perform public.accept_elderly_transfer(b,m,c);
    raise exception 'replayed';
  exception when insufficient_privilege then null; end;
  if has_table_privilege('authenticated','public.elderly_transfer_consents','select,insert,update,delete')
    or has_function_privilege('anon','public.preview_elderly_transfer(uuid)','execute')
    then raise exception 'grants'; end if;
end;
$$;
set constraints all immediate;
select pass('ELD.3E consent, isolation, lifecycle, copy and rollback');
select * from finish();
rollback;
