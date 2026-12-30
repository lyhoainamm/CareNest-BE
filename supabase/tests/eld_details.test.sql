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
  insert into public.care_assignments(family_id,family_profile_id,caregiver_member_id,assigned_by_member_id)
    select a,current_setting('test.p2')::uuid,current_setting('test.m4')::uuid,id
    from public.family_members where family_id=a and role='owner';
end;
$$;

-- Require a valid primary at each statement boundary, even before commit.
set constraints public.eld_primary_contact immediate;
set local role authenticated;
do $$
declare
  prefix constant text := '33000000-0000-4000-8000-00000000000';
  a uuid := current_setting('test.a')::uuid;
  b uuid := current_setting('test.b')::uuid;
  p uuid := current_setting('test.p2')::uuid;
  q uuid := current_setting('test.p3')::uuid;
  m uuid := current_setting('test.m5')::uuid;
  kind text;
  item uuid;
  first_id uuid;
  second_id uuid;
  third_id uuid;
  d jsonb;
  bad jsonb;
  contact jsonb := '{"full_name":"C","relationship":"Friend","phone":"01234"}';
begin
  if public.get_elderly_details(a,p) is distinct from
    '{"conditions":[],"allergies":[],"contacts":[]}'::jsonb then raise exception 'empty lists'; end if;
  foreach kind in array array['condition','allergy'] loop
    foreach bad in array array['{}'::jsonb,'{"name":""}','{"name":"  "}','{"name":12}',
        '{"name":"A","notes":true}','{"name":"A","family_profile_id":null}'] loop
      begin
        perform public.save_elderly_item(a,p,kind,bad);
        raise exception 'invalid item';
      exception when invalid_parameter_value then null; end;
    end loop;
    item := public.save_elderly_item(a,p,kind,'{"name":"A","notes":"note"}');
    perform set_config('test.'||kind,item::text,true);
    perform public.save_elderly_item(a,p,kind,'{"name":"B","notes":null}',item);
    begin
      perform public.save_elderly_item(a,q,kind,'{"name":"wrong"}',item);
      raise exception 'cross-profile item';
    exception when insufficient_privilege then null; end;
    begin
      perform public.archive_elderly_item(b,p,kind,item);
      raise exception 'cross-family archive';
    exception when insufficient_privilege then null; end;
  end loop;
  foreach bad in array array[contact-'phone',contact-'relationship',contact-'full_name',
      contact||'{"phone":123}',contact||'{"relationship":"  "}',contact||'{"phone":"abc"}',
      contact||'{"full_name":"  "}',contact||'{"is_primary":true}'] loop
    begin
      perform public.save_emergency_contact(a,p,bad);
      raise exception 'bad contact';
    exception when invalid_parameter_value then null; end;
  end loop;
  begin
    perform public.save_emergency_contact(a,p,contact||jsonb_build_object('member_id',current_setting('test.m6')));
    raise exception 'foreign contact';
  exception when insufficient_privilege then null; end;
  first_id := public.save_emergency_contact(a,p,contact);
  item := public.save_emergency_contact(a,p,contact);
  perform public.archive_elderly_item(a,p,'contact',item);
  if (public.get_elderly_details(a,p)#>>'{contacts,0,id}')::uuid is distinct from first_id
    then raise exception 'secondary removal changed primary'; end if;
  begin
    perform public.set_primary_emergency_contact(a,p,item);
    raise exception 'promoted archived contact';
  exception when insufficient_privilege then null; end;
  second_id := public.save_emergency_contact(a,p,contact||jsonb_build_object('member_id',m));
  third_id := public.save_emergency_contact(a,p,contact||'{"full_name":"Third"}');
  perform public.save_emergency_contact(a,p,'{"relationship":"Family"}',first_id);
  d := public.get_elderly_details(a,p);
  if (d#>>'{contacts,0,id}')::uuid is distinct from first_id
    or d#>>'{contacts,0,relationship}' is distinct from 'Family'
    or d#>>'{contacts,0,phone}' is distinct from '01234'
    or d#>>'{contacts,0,is_primary}' is distinct from 'true'
    or d#>>'{conditions,0,name}' is distinct from 'B'
    or d#>>'{allergies,0,name}' is distinct from 'B'
    or d#>'{conditions,0,notes}' is distinct from 'null'::jsonb then raise exception 'snapshot'; end if;
  begin
    perform public.set_primary_emergency_contact(a,q,first_id);
    raise exception 'cross-profile primary';
  exception when insufficient_privilege then null; end;
  begin
    perform public.save_emergency_contact(a,q,contact,second_id);
    raise exception 'cross-profile edit';
  exception when insufficient_privilege then null; end;

  for n in 2..7 loop
    perform set_config('request.jwt.claim.sub',prefix||n,true);
    d := public.get_elderly_details(a,p);
    if (d is not null) <> (n in (2,4)) or public.get_elderly_details(b,p) is not null
       or (n=4 and public.get_elderly_details(a,q) is not null)
      then raise exception 'read scope'; end if;
    begin
      perform public.save_elderly_item(a,p,'allergy','{"name":"X"}');
      raise exception 'unauthorized item';
    exception when insufficient_privilege then null; end;
    begin
      perform public.save_emergency_contact(a,p,contact);
      raise exception 'unauthorized contact';
    exception when insufficient_privilege then null; end;
    begin
      perform public.set_primary_emergency_contact(a,p,second_id);
      raise exception 'unauthorized primary';
    exception when insufficient_privilege then null; end;
    begin
      perform public.archive_elderly_item(a,p,'contact',first_id);
      raise exception 'unauthorized archive';
    exception when insufficient_privilege then null; end;
  end loop;
  perform set_config('request.jwt.claim.sub',prefix||'1',true);
  perform public.set_primary_emergency_contact(a,p,third_id);
  if (public.get_elderly_details(a,p)#>>'{contacts,0,id}')::uuid is distinct from third_id
    then raise exception 'manual primary switch'; end if;
  perform public.archive_elderly_item(a,p,'contact',third_id);
  if (public.get_elderly_details(a,p)#>>'{contacts,0,id}')::uuid is distinct from first_id
    then raise exception 'earliest not promoted'; end if;
  perform public.remove_family_member(a,m);
  perform public.set_primary_emergency_contact(a,p,second_id);
  perform public.set_primary_emergency_contact(a,p,first_id);
  begin
    perform public.save_emergency_contact(a,p,contact||jsonb_build_object('member_id',m));
    raise exception 'inactive member link';
  exception when insufficient_privilege then null; end;
  perform public.archive_elderly_item(a,p,'contact',first_id);
  if (public.get_elderly_details(a,p)#>>'{contacts,0,id}')::uuid is distinct from second_id
    then raise exception 'snapshot lost'; end if;
  perform public.archive_elderly_item(a,p,'contact',second_id);
  foreach kind in array array['condition','allergy'] loop
    item := current_setting('test.'||kind)::uuid;
    perform public.archive_elderly_item(a,p,kind,item);
    begin
      perform public.save_elderly_item(a,p,kind,'{"name":"X"}',item);
      raise exception 'updated archived item';
    exception when insufficient_privilege then null; end;
  end loop;
  if public.get_elderly_details(a,p) is distinct from '{"conditions":[],"allergies":[],"contacts":[]}'::jsonb
    then raise exception 'archived items visible'; end if;
  perform public.archive_elderly_profile(a,p);
  begin
    perform public.save_emergency_contact(a,p,contact);
    raise exception 'archived profile write';
  exception when insufficient_privilege then null; end;
  begin
    perform public.save_elderly_item(a,p,'condition','{"name":"X"}');
    raise exception 'archived profile write';
  exception when insufficient_privilege then null; end;
  perform public.restore_elderly_profile(a,p);
  perform set_config('request.jwt.claim.sub',prefix||'4',true);
  if public.get_elderly_details(a,p) is not null then raise exception 'revoked access'; end if;
  begin
    delete from public.emergency_contacts;
    raise exception 'direct delete';
  exception when insufficient_privilege then null; end;
end;
$$;
reset role;
set constraints all immediate;
do $$
declare p uuid := current_setting('test.p2')::uuid;
begin
  if (select count(*) from public.emergency_contacts where family_profile_id=p and archived_at is not null) <> 4
    or not exists (select from public.emergency_contacts where family_profile_id=p
      and member_id=current_setting('test.m5')::uuid and phone='01234' and archived_at is not null)
    or not exists (select from public.elderly_conditions where family_profile_id=p and archived_at is not null)
    or not exists (select from public.elderly_allergies where family_profile_id=p and archived_at is not null)
    then raise exception 'missing history'; end if;
end;
$$;
do $$
begin
  if (select count(*) from pg_proc where pronamespace='public'::regnamespace
    and proname in ('get_elderly_details','save_elderly_item','save_emergency_contact',
                    'set_primary_emergency_contact','archive_elderly_item')
    and prosecdef and 'search_path=""'=any(proconfig)
    and has_function_privilege('authenticated',oid,'execute')
    and not has_function_privilege('anon',oid,'execute')
    and not has_function_privilege('service_role',oid,'execute')) <> 5
    then raise exception 'unexpected RPC privileges'; end if;
end;
$$;
select pass('ELD.3C CRUD, primary contacts, authorization, isolation and history');
select * from finish();
rollback;
