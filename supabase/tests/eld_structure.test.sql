begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

do $$
declare
  t regclass;
  n text;
  a uuid;
  b uuid;
  u uuid := gen_random_uuid();
  e uuid := gen_random_uuid();
  e2 uuid := gen_random_uuid();
  c uuid := gen_random_uuid();
  m uuid;
  m2 uuid;
  owner_id uuid;
  carer uuid;
  other uuid;
  p uuid;
  primary_id uuid;
begin
  foreach n in array array['elderly_profiles','elderly_family_profiles','elderly_conditions',
      'elderly_allergies','emergency_contacts','care_assignments'] loop
    t := ('public.' || n)::regclass;
    if not (select relrowsecurity from pg_class where oid=t)
       or exists (select from pg_policy where polrelid=t)
       or has_any_column_privilege('authenticated',t,'SELECT,INSERT,UPDATE,REFERENCES')
       or has_any_column_privilege('anon',t,'SELECT,INSERT,UPDATE,REFERENCES')
       or has_table_privilege('authenticated',t,'DELETE,TRUNCATE')
       or has_table_privilege('anon',t,'DELETE,TRUNCATE')
    then raise exception 'Unsafe access on %', n; end if;
  end loop;
  insert into auth.users(id) values (u),(e),(e2),(c);
  perform set_config('request.jwt.claim.sub',u::text,true);
  a := public.create_family('A');
  b := public.create_family('B');
  select id into strict owner_id from public.family_members where family_id=a;
  insert into public.family_members(family_id,user_id,role) values(a,e,'elderly') returning id into m;
  insert into public.family_members(family_id,user_id,role) values(a,e2,'elderly') returning id into m2;
  insert into public.family_members(family_id,user_id,role) values(a,c,'caregiver') returning id into carer;
  insert into public.family_members(family_id,user_id,role) values(b,c,'caregiver') returning id into other;
  begin
    insert into public.family_members(family_id,user_id,role) values(b,e,'caregiver');
    raise exception 'elderly joined second family';
  exception when exclusion_violation then null; end;
  begin
    insert into public.family_members(family_id,user_id,role) values(b,e,'elderly');
    raise exception 'two active elderly memberships';
  exception when unique_violation then null; end;
  begin
    perform public.change_member_role(a,carer,'elderly');
    raise exception 'direct role switch';
  exception when check_violation then null; end;
  begin
    insert into public.elderly_profiles(user_id) values(gen_random_uuid());
    raise exception 'missing auth account';
  exception when foreign_key_violation then null; end;
  insert into public.elderly_profiles(user_id) values(e),(e2);
  begin
    insert into public.elderly_profiles(user_id) values(e);
    raise exception 'duplicate identity';
  exception when unique_violation then null; end;
  begin
    insert into public.elderly_family_profiles(family_id,member_id,profile_id,full_name)
      values(a,m,e2,'Wrong');
    raise exception 'identity mismatch';
  exception when foreign_key_violation then null; end;
  insert into public.elderly_family_profiles(family_id,member_id,profile_id,full_name)
    values(a,m,e,'E') returning id into p;
  insert into public.elderly_family_profiles(family_id,member_id,profile_id,full_name)
    values(a,m2,e2,'E2');
  begin
    update public.elderly_family_profiles set height_cm = -1 where id=p;
    raise exception 'invalid height';
  exception when check_violation then null; end;
  insert into public.elderly_conditions(family_profile_id,name) values(p,'Condition');
  insert into public.elderly_allergies(family_profile_id,name) values(p,'Allergy');
  begin
    delete from public.elderly_conditions where family_profile_id=p;
    raise exception 'hard delete';
  exception when check_violation then null; end;
  begin
    insert into public.care_assignments(family_id,family_profile_id,caregiver_member_id,assigned_by_member_id)
      values(a,p,other,owner_id);
    raise exception 'cross family';
  exception when foreign_key_violation or check_violation then null; end;
  insert into public.care_assignments(family_id,family_profile_id,caregiver_member_id,assigned_by_member_id)
    values(a,p,carer,owner_id);
  begin
    insert into public.care_assignments(family_id,family_profile_id,caregiver_member_id,assigned_by_member_id)
      values(a,p,carer,owner_id);
    raise exception 'duplicate assignment';
  exception when unique_violation then null; end;
  insert into public.emergency_contacts(family_id,family_profile_id,member_id,full_name,relationship,phone,is_primary)
    values(a,p,carer,'C','Family','0123',true) returning id into primary_id;
  insert into public.emergency_contacts(family_id,family_profile_id,full_name,relationship,phone)
    values(a,p,'Manual','Family','0456');
  set constraints all immediate;
  begin
    update public.emergency_contacts set is_primary=true where family_profile_id=p;
    raise exception 'two primary contacts';
  exception when unique_violation then null; end;
  begin
    update public.emergency_contacts set archived_at=clock_timestamp() where id=primary_id;
    raise exception 'no primary contact';
  exception when check_violation then null; end;
  set constraints all deferred;
  update public.elderly_family_profiles set archived_at=clock_timestamp() where id=p;
  update public.elderly_family_profiles set archived_at=null where id=p;
  if exists(select from public.care_assignments where family_profile_id=p and revoked_at is null)
    then raise exception 'assignment revived'; end if;
  perform public.remove_family_member(a,m);
  begin
    update public.elderly_family_profiles set archived_at=null where id=p;
    raise exception 'restored departed profile';
  exception when check_violation then null; end;
  insert into public.family_members(family_id,user_id,role) values(b,e,'elderly') returning id into m;
  insert into public.elderly_family_profiles(family_id,member_id,profile_id,full_name) values(b,m,e,'New');
  if exists(select from public.elderly_conditions d join public.elderly_family_profiles f
    on f.id=d.family_profile_id where f.family_id=b) then raise exception 'history leaked'; end if;
  set constraints all immediate;
end;
$$;
select pass('ELD constraints, assignments, isolation and RLS grants');
set local role authenticated;
do $$
begin
  begin
    perform id from public.elderly_family_profiles;
    raise exception 'direct health read';
  exception when insufficient_privilege then null; end;
end;
$$;
reset role;
select pass('Direct client read denied');
select * from finish();
rollback;
