-- SQL Editor: thay đúng ba email thử nghiệm rồi chạy toàn bộ một lần.
-- A sở hữu hai nhóm mới, B chăm sóc nhóm đích, C chưa thuộc nhóm nào.
begin;
do $$
declare
  emails text[] := array['owner-a@example.com','owner-b@example.com','elderly@example.com'];
  ids uuid[] := '{}';
  account uuid;
begin
  for i in 1..3 loop
    select id into strict account from auth.users where lower(email)=lower(trim(emails[i]));
    if account=any(ids) then raise exception 'Cần ba tài khoản khác nhau'; end if;
    ids := array_append(ids,account);
    perform set_config('eld.user'||i,account::text,true);
  end loop;
exception when no_data_found or too_many_rows then
  raise exception 'Kiểm tra lại ba email thử nghiệm';
end;
$$;

create temporary table eld_results (
  n int primary key, label text, passed boolean default false, detail text default 'Chưa chạy'
);
insert into eld_results(n,label) values
  (12,'Caregiver không thể đồng ý thay'),
  (13,'Tạo hồ sơ mới khi chưa phản hồi'),
  (14,'Không ghi đè hồ sơ mới'),
  (15,'Rời nhóm vô hiệu hóa đồng ý'),
  (16,'Tham gia lại cần đồng ý mới'),
  (17,'Bảo toàn hồ sơ nguồn, bệnh nền và dị ứng');
grant select,update on eld_results to authenticated;

-- Các helper tạm chạy dưới quyền người gọi, chỉ chuyển danh tính JWT.
create function pg_temp.actor(i int) returns void language plpgsql security invoker as $$
declare sub text := current_setting('eld.user'||i);
begin
  perform set_config('request.jwt.claim.sub',sub,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',sub,'role','authenticated')::text,true);
  if auth.uid() is distinct from sub::uuid then raise exception 'JWT'; end if;
end;
$$;

create function pg_temp.join_group(f uuid,i int,r text) returns uuid language plpgsql security invoker as $$
declare invite text; member uuid;
begin
  perform pg_temp.actor(1);
  select code into strict invite from public.create_family_invitation(f,r);
  perform pg_temp.actor(i);
  if public.accept_family_invitation(invite) is distinct from f then raise exception 'Join'; end if;
  select member_id into strict member from public.list_my_families() where family_id=f and role=r;
  return member;
end;
$$;

create function pg_temp.leave_group(f uuid) returns void language plpgsql security invoker as $$
declare tick timestamptz;
begin
  perform pg_temp.actor(3);
  perform public.leave_family(f);
  tick := clock_timestamp();
  if exists(select from public.list_my_families()) then raise exception 'Exit'; end if;
  -- Mã mới phải được cấp sau left_at, kể cả khi đồng hồ có độ phân giải thấp.
  while clock_timestamp() <= tick loop perform pg_sleep(0.001); end loop;
end;
$$;

set local role authenticated;
do $$
declare
  src uuid; dst uuid; m uuid; prior uuid; p uuid; copied uuid; blank uuid;
  old_consent uuid; approval uuid; condition_id uuid; allergy_id uuid;
  v text; old_version text; snapshot jsonb;
  stage text := 'Chuẩn bị';
  rejected boolean;
begin
  for i in 1..3 loop
    perform pg_temp.actor(i);
    if exists(select from public.list_my_families() where i=3 or role='elderly') then
      raise exception 'Membership' using errcode='ZX001';
    end if;
  end loop;
  perform pg_temp.actor(1);
  src := public.create_family('ELD-S-'||gen_random_uuid());
  dst := public.create_family('ELD-D-'||gen_random_uuid());
  perform pg_temp.join_group(dst,2,'caregiver');
  m := pg_temp.join_group(src,3,'elderly');
  perform pg_temp.actor(1);
  p := public.create_elderly_profile(src,m,'{"full_name":"Fixture","birth_date":"1950-02-01",
    "gender":"X","blood_type":"A","height_cm":160,"weight_kg":55,"health_notes":"source",
    "address":"local","phone":"01234"}');
  condition_id := public.save_elderly_item(src,p,'condition','{"name":"Test C","notes":"C1"}');
  allergy_id := public.save_elderly_item(src,p,'allergy','{"name":"Test A","notes":"A1"}');
  snapshot := public.get_elderly_profile(src,p);
  perform pg_temp.leave_group(src);
  prior := pg_temp.join_group(dst,3,'elderly');
  old_version := public.preview_elderly_transfer(dst)->>'version';
  if old_version is null then raise exception 'Source'; end if;

  stage := '12';
  perform pg_temp.actor(2);
  rejected := false;
  begin
    perform public.decide_elderly_transfer(dst,old_version,true);
  exception when sqlstate '42501' then rejected := true; end;
  perform pg_temp.actor(1);
  update eld_results set passed=rejected and public.pending_elderly_transfer(dst,prior) is null,
    detail='42501 và không có đồng ý' where n=12;

  stage := '15';
  perform pg_temp.actor(3);
  old_consent := public.decide_elderly_transfer(dst,old_version,true);
  perform pg_temp.actor(1);
  if old_consent is null or public.pending_elderly_transfer(dst,prior) is distinct from old_consent
    then raise exception 'Approval'; end if;
  perform pg_temp.leave_group(dst);
  perform pg_temp.actor(1);
  if public.pending_elderly_transfer(dst,prior) is not null then raise exception 'Still pending'; end if;
  perform set_config('eld.invalidated',old_consent::text,true);

  stage := '16';
  m := pg_temp.join_group(dst,3,'elderly');
  v := public.preview_elderly_transfer(dst)->>'version';
  if m=prior or v is null or v=old_version then raise exception 'Membership'; end if;
  begin
    perform public.decide_elderly_transfer(dst,old_version,true);
    raise exception 'Old version';
  exception when sqlstate '42501' then null; end;
  perform pg_temp.actor(1);
  if public.pending_elderly_transfer(dst,m) is not null or exists(
    select from public.list_elderly_profiles(dst) where member_id=m) then raise exception 'Automatic'; end if;
  foreach prior in array array[prior,m] loop
    begin
      perform public.accept_elderly_transfer(dst,prior,old_consent);
      raise exception 'Reused';
    exception when sqlstate '42501' then null; end;
  end loop;
  perform pg_temp.actor(3);
  approval := public.decide_elderly_transfer(dst,v,true);
  perform pg_temp.actor(1);
  copied := public.accept_elderly_transfer(dst,m,approval);
  if copied is null or copied=p or approval=old_consent
    or public.get_elderly_profile(dst,copied)->>'health_notes' is distinct from 'source'
    or public.get_elderly_details(dst,copied)#>>'{conditions,0,name}' is distinct from 'Test C'
    or public.get_elderly_details(dst,copied)#>>'{allergies,0,name}' is distinct from 'Test A'
    then raise exception 'Copy'; end if;
  update eld_results set passed=true,detail='Từ chối mã cũ, tiếp nhận bằng đồng ý mới' where n=16;
  perform set_config('eld.source',p::text,true);
  perform set_config('eld.snapshot',snapshot::text,true);
  perform set_config('eld.condition',condition_id::text,true);
  perform set_config('eld.allergy',allergy_id::text,true);

  stage := '13';
  perform pg_temp.leave_group(dst);
  m := pg_temp.join_group(src,3,'elderly');
  v := public.preview_elderly_transfer(src)->>'version';
  perform pg_temp.actor(1);
  if v is null or public.pending_elderly_transfer(src,m) is not null then raise exception 'Unexpected'; end if;
  -- Đối chứng 14: quyết định đúng lần tham gia, nhưng owner tạo hồ sơ
  -- trước khi tiếp nhận. Hoàn tác riêng để ca 13 vẫn chưa có phản hồi.
  stage := '14';
  begin
    perform pg_temp.actor(3);
    old_consent := public.decide_elderly_transfer(src,v,true);
    perform pg_temp.actor(1);
    if old_consent is null or public.pending_elderly_transfer(src,m) is distinct from old_consent
      then raise exception 'Missing approval'; end if;
    blank := public.create_elderly_profile(src,m,'{"full_name":"Fresh","birth_date":"1960-01-01","gender":"X"}');
    snapshot := public.get_elderly_profile(src,blank);
    begin
      perform public.accept_elderly_transfer(src,m,old_consent);
      raise exception 'Overwrite';
    exception when sqlstate '42501' then null; end;
    if public.pending_elderly_transfer(src,m) is not null
      or snapshot->>'full_name' is distinct from 'Fresh'
      or public.get_elderly_profile(src,blank) is distinct from snapshot
      then raise exception 'Profile changed'; end if;
    raise sqlstate 'ZZ014';
  exception when sqlstate 'ZZ014' then null; end;
  stage := '13';
  if public.pending_elderly_transfer(src,m) is not null then raise exception 'Unexpected'; end if;
  blank := public.create_elderly_profile(src,m,'{"full_name":"Fresh","birth_date":"1960-01-01","gender":"X"}');
  snapshot := public.get_elderly_profile(src,blank);
  if blank=p or snapshot->>'full_name' is distinct from 'Fresh'
    or snapshot->>'health_notes' is not null then raise exception 'Fresh'; end if;
  update eld_results set passed=true,detail='Hồ sơ độc lập' where n=13;

  stage := '14';
  perform pg_temp.actor(3);
  if public.preview_elderly_transfer(src) is not null then raise exception 'Unexpected preview'; end if;
  begin
    perform public.decide_elderly_transfer(src,v,true);
    raise exception 'Late approval';
  exception when sqlstate '42501' then null; end;
  perform pg_temp.actor(1);
  begin
    perform public.accept_elderly_transfer(src,m,approval);
    raise exception 'Overwrite';
  exception when sqlstate '42501' then null; end;
  update eld_results set passed=public.get_elderly_profile(src,blank)=snapshot
    and public.get_elderly_details(src,blank)='{"conditions":[],"allergies":[],"contacts":[]}'::jsonb
    and (select count(*) from public.list_elderly_profiles(src) where member_id=m)=1,
    detail='42501 và hồ sơ không đổi' where n=14;
exception when others then
  update eld_results set detail='Đã hoàn tác tại bước '||stage||' · SQLSTATE '||sqlstate;
end;
$$;
reset role;

-- Chỉ đối soát cuối, không thực hiện RPC với quyền quản trị.
update eld_results set passed=exists(
  select from public.elderly_transfer_consents where id=nullif(current_setting('eld.invalidated',true),'')::uuid
    and elderly_id=current_setting('eld.user3')::uuid and status='invalidated'
    and close_reason='membership_ended' and closed_at is not null and accepted_at is null
), detail='Đối soát invalidated' where n=15 and detail='Chưa chạy';

update eld_results set passed=exists(
  select from public.elderly_family_profiles p
  where p.id=nullif(current_setting('eld.source',true),'')::uuid and p.archived_at is not null
    and p.profile_id=current_setting('eld.user3')::uuid
    and to_jsonb(p) @> (current_setting('eld.snapshot',true)::jsonb - 'archived_at' - 'updated_at')
    and exists(select from public.elderly_conditions where family_profile_id=p.id
      and id=current_setting('eld.condition')::uuid and name='Test C' and notes='C1' and archived_at is null)
    and exists(select from public.elderly_allergies where family_profile_id=p.id
      and id=current_setting('eld.allergy')::uuid and name='Test A' and notes='A1' and archived_at is null)
), detail='Đối soát nguồn và hai mục con' where n=17 and detail='Chưa chạy';

select n as "STT",label as "Kiểm thử",case when passed then 'PASS' else 'FAIL' end as "Kết quả",
  detail as "Đối soát" from eld_results order by n;
rollback;
