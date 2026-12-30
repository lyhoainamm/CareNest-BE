begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

select ok(c.relrowsecurity and not exists (
  select 1 from pg_policy p where p.polrelid = c.oid and not (
    p.polcmd = 'r' and p.polroles = array['authenticated'::regrole::oid] and
    ((c.relname = 'families' and p.polname = 'families_read_member') or
     (c.relname = 'family_members' and p.polname = 'members_read_family'))
  )
), c.relname || ' has RLS and only scoped read policies')
from pg_class c where c.oid in ('public.families'::regclass,
  'public.family_members'::regclass, 'public.family_invitations'::regclass);

select ok(not has_table_privilege(r, t, 'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER'),
  r || ' has no table-wide grants on ' || t)
from unnest(array['anon','authenticated']) r
cross join unnest(array['public.families','public.family_members','public.family_invitations']) t;

-- Fixtures exist only inside this transaction. A owns two families.
insert into auth.users (id) values
  ('00000000-0000-4000-8000-000000000001'),
  ('00000000-0000-4000-8000-000000000002');
set local request.jwt.claim.sub = '00000000-0000-4000-8000-000000000001';
insert into public.families (name) values ('A'), ('B');
set constraints all immediate;

do $$
declare
  u uuid := auth.uid();
  v uuid := '00000000-0000-4000-8000-000000000002';
  a uuid;
  b uuid;
  m uuid;
  i uuid;
begin
  select f.id, fm.id into strict a, m from public.families f
    join public.family_members fm on fm.family_id = f.id
    where f.name = 'A' and fm.user_id = u and fm.role = 'owner';
  select f.id into strict b from public.families f
    join public.family_members fm on fm.family_id = f.id
    where f.name = 'B' and fm.user_id = u and fm.role = 'owner';
  begin
    insert into public.family_members(family_id,user_id,role) values(a,u,'caregiver');
    raise exception 'duplicate membership';
  exception when unique_violation then null; end;
  begin
    insert into public.family_members(family_id,user_id,role) values(a,v,'owner');
    raise exception 'two owners';
  exception when unique_violation then null; end;
  begin
    update public.family_members set left_at = now() where id = m;
    raise exception 'missing owner';
  exception when check_violation then null; end;
  begin
    insert into public.family_invitations(family_id,invited_by_member_id,invited_role,code_hash)
      values(b,m,'caregiver',repeat('a',64));
    raise exception 'cross-family invitation';
  exception when foreign_key_violation then null; end;
  begin
    insert into public.family_invitations(family_id,invited_by_member_id,invited_role,code_hash,elderly_profile_id)
      values(a,m,'elderly',repeat('a',64),gen_random_uuid());
    raise exception 'invitation prelinked to profile';
  exception when check_violation then null; end;
  insert into public.family_invitations(family_id,invited_by_member_id,invited_role,code_hash)
    values(a,m,'elderly',repeat('c',64));
  begin
    insert into public.family_invitations(family_id,invited_by_member_id,invited_role,code_hash)
      values(a,m,'caregiver','012345');
    raise exception 'plaintext code';
  exception when check_violation then null; end;
  insert into public.family_invitations(family_id,invited_by_member_id,invited_role,code_hash)
    values(a,m,'caregiver',repeat('a',64)) returning id into i;
  begin
    update public.family_invitations set used_at = expires_at, accepted_by_user_id = v where id = i;
    raise exception 'expired invitation';
  exception when check_violation then null; end;
  update public.family_invitations set used_at = now(), accepted_by_user_id = v where id = i;
  begin
    update public.family_invitations set used_at = null, accepted_by_user_id = null where id = i;
    raise exception 'reopened invitation';
  exception when check_violation then null; end;
  insert into public.family_invitations(family_id,invited_by_member_id,invited_role,code_hash,revoked_at)
    values(a,m,'caregiver',repeat('b',64),now()) returning id into i;
  begin
    update public.family_invitations set used_at = now(), accepted_by_user_id = v where id = i;
    raise exception 'accepted after revocation';
  exception when check_violation then null; end;

  insert into public.family_members(family_id,user_id,role) values(a,v,'caregiver');
  update public.family_members set left_at = now() where family_id = a and user_id = v;
  insert into public.family_members(family_id,user_id,role) values(a,v,'caregiver');
  if (select count(*) from public.family_members where family_id = a and user_id = v) <> 2 then
    raise exception 'lost membership history';
  end if;
  set constraints all deferred;
  update public.family_members set role = 'caregiver' where id = m;
  update public.family_members set role = 'owner' where family_id = a and user_id = v and left_at is null;
  set constraints all immediate;
  update public.families set dissolved_at = now() where id = b;
  update public.family_members set left_at = now() where family_id = b;
end;
$$;
select pass('Owner, transfer, rejoining, dissolution and invitation constraints');
select * from finish();
rollback;
