-- ELD.3D.1. Only active owners can see revoked assignment history.
do $assignments$
begin
create function public.list_care_assignments(p_family_id uuid)
returns table(assignment_id uuid, profile_id uuid, caregiver_member_id uuid,
  assigned_by_member_id uuid, assigned_at timestamptz, revoked_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select c.id,c.family_profile_id,c.caregiver_member_id,c.assigned_by_member_id,
    c.assigned_at,c.revoked_at
  from public.care_assignments c
  join public.families f on f.id=c.family_id and f.dissolved_at is null
  join public.family_members actor on actor.family_id=f.id and actor.left_at is null
    and actor.user_id=(select auth.uid())
  join public.elderly_family_profiles p on p.id=c.family_profile_id and p.family_id=f.id
  where f.id=p_family_id and (
    actor.role='owner' or (c.revoked_at is null and p.archived_at is null and (
      (actor.role='caregiver' and actor.id=c.caregiver_member_id)
      or (actor.role='elderly' and actor.id=p.member_id)
    ))
  )
  order by c.assigned_at desc,c.id
$$;

create function public.assign_caregiver(
  p_family_id uuid, p_profile_id uuid, p_caregiver_member_id uuid
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
  actor uuid;
  result uuid;
begin
  perform fam_private.eld_lock_profile(p_family_id,p_profile_id,false);
  select id into strict actor from public.family_members
    where family_id=p_family_id and user_id=auth.uid() and left_at is null and role='owner';
  perform from public.family_members where id=p_caregiver_member_id
    and family_id=p_family_id and left_at is null and role='caregiver' for update;
  if not found then raise insufficient_privilege; end if;

  insert into public.care_assignments(
    family_id,family_profile_id,caregiver_member_id,assigned_by_member_id
  ) values (p_family_id,p_profile_id,p_caregiver_member_id,actor)
  on conflict (caregiver_member_id,family_profile_id) where revoked_at is null
  do nothing returning id into result;
  if result is null then raise unique_violation; end if;
  return result;
end;
$$;

create function public.revoke_care_assignment(p_family_id uuid, p_assignment_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform fam_private.lock_member(p_family_id,true);
  update public.care_assignments set revoked_at=clock_timestamp()
    where family_id=p_family_id and id=p_assignment_id and revoked_at is null;
  if not found then raise insufficient_privilege; end if;
end;
$$;

revoke all on function public.list_care_assignments(uuid),
  public.assign_caregiver(uuid,uuid,uuid), public.revoke_care_assignment(uuid,uuid)
  from public,anon,service_role;
grant execute on function public.list_care_assignments(uuid),
  public.assign_caregiver(uuid,uuid,uuid), public.revoke_care_assignment(uuid,uuid)
  to authenticated;
end;
$assignments$;
