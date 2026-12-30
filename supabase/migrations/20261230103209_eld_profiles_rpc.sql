-- ELD.3B. p_profile_id always means elderly_family_profiles.id, never an Auth ID.
-- Publish the RPCs and their restricted grants atomically.
do $eld_profiles$
begin

-- Invoker helpers are internal to the six authenticated entry points.
create function fam_private.eld_visible(p_family_id uuid)
returns setof public.elderly_family_profiles
language sql stable set search_path = '' as $$
  select p.*
  from public.elderly_family_profiles p
  join public.families f on f.id = p.family_id and f.dissolved_at is null
  join public.family_members subject on subject.id = p.member_id
    and subject.family_id = p.family_id and subject.user_id = p.profile_id
    and subject.role = 'elderly' and subject.left_at is null
  join public.family_members actor on actor.family_id = p.family_id
    and actor.user_id = (select auth.uid()) and actor.left_at is null
  where p.family_id = p_family_id and (
    actor.role = 'owner' or (p.archived_at is null and (
      (actor.role = 'elderly' and actor.id = p.member_id)
      or (actor.role = 'caregiver' and exists (
        select from public.care_assignments c
        where c.family_id = p.family_id and c.family_profile_id = p.id
          and c.caregiver_member_id = actor.id and c.revoked_at is null
      ))
    ))
  )
$$;

create function public.list_elderly_profiles(p_family_id uuid)
returns table(id uuid, member_id uuid, full_name text, archived_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select p.id, p.member_id, p.full_name, p.archived_at
  from fam_private.eld_visible(p_family_id) p
  order by p.archived_at nulls first, p.full_name, p.id
$$;

create function public.get_elderly_profile(p_family_id uuid, p_profile_id uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'id',p.id, 'member_id',p.member_id, 'full_name',p.full_name,
    'birth_date',p.birth_date, 'gender',p.gender, 'address',p.address,
    'phone',p.phone, 'blood_type',p.blood_type, 'height_cm',p.height_cm,
    'weight_kg',p.weight_kg, 'health_notes',p.health_notes,
    'archived_at',p.archived_at, 'created_at',p.created_at, 'updated_at',p.updated_at
  )
  from fam_private.eld_visible(p_family_id) p where p.id = p_profile_id
$$;

-- Missing keys retain their previous values. JSON null clears an optional field.
create function fam_private.eld_validate(
  base public.elderly_family_profiles, payload jsonb
) returns public.elderly_family_profiles
language plpgsql set search_path = '' as $$
declare
  result public.elderly_family_profiles;
  k text;
  v jsonb;
begin
  if jsonb_typeof(payload) is distinct from 'object' or payload = '{}'::jsonb then
    raise invalid_parameter_value;
  end if;
  for k, v in select key, value from jsonb_each(payload) loop
    if k in ('height_cm','weight_kg') then
      if jsonb_typeof(v) not in ('number','null') then raise invalid_parameter_value; end if;
    elsif k in ('full_name','birth_date','gender','address','phone','blood_type','health_notes') then
      if jsonb_typeof(v) not in ('string','null') then raise invalid_parameter_value; end if;
    else
      raise invalid_parameter_value;
    end if;
  end loop;
  if payload ? 'birth_date' and (payload->>'birth_date') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
    raise invalid_parameter_value;
  end if;

  result := jsonb_populate_record(base, payload);
  result.full_name := btrim(result.full_name);
  result.gender := btrim(result.gender);
  if coalesce(result.full_name,'') !~ '[^[:space:]]'
     or coalesce(result.gender,'') !~ '[^[:space:]]'
     or result.birth_date is null or not isfinite(result.birth_date) or result.birth_date > current_date
     or result.height_cm <= 0 or result.weight_kg <= 0 then
    raise invalid_parameter_value;
  end if;
  return result;
exception when data_exception then
  raise invalid_parameter_value using message = 'Invalid profile fields';
end;
$$;

create function public.create_elderly_profile(p_family_id uuid, p_member_id uuid, p_data jsonb)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  account uuid;
  item public.elderly_family_profiles;
  result uuid;
begin
  -- FAM lock serializes creates with owner changes, departure and dissolution.
  perform fam_private.lock_member(p_family_id, true);
  select m.user_id into account from public.family_members m
    where m.family_id = p_family_id and m.id = p_member_id
      and m.role = 'elderly' and m.left_at is null for update;
  if not found then raise insufficient_privilege; end if;

  item := fam_private.eld_validate(null::public.elderly_family_profiles, p_data);
  insert into public.elderly_profiles(user_id) values(account) on conflict (user_id) do nothing;
  -- Reuse only the identity. Never copy values from another membership.
  insert into public.elderly_family_profiles(
    family_id,member_id,profile_id,full_name,birth_date,gender,address,phone,
    blood_type,height_cm,weight_kg,health_notes
  ) values (
    p_family_id,p_member_id,account,item.full_name,item.birth_date,item.gender,item.address,item.phone,
    item.blood_type,item.height_cm,item.weight_kg,item.health_notes
  ) returning id into result;
  return result;
exception when unique_violation then
  raise unique_violation using message = 'Profile already exists; restore if archived';
end;
$$;

create function fam_private.eld_lock_profile(p_family_id uuid, p_profile_id uuid, archived boolean)
returns public.elderly_family_profiles language plpgsql set search_path = '' as $$
declare item public.elderly_family_profiles;
begin
  perform fam_private.lock_member(p_family_id, true);
  select p.* into item from public.elderly_family_profiles p
    join public.family_members m on m.id = p.member_id and m.family_id = p.family_id
      and m.user_id = p.profile_id and m.role = 'elderly' and m.left_at is null
    where p.family_id = p_family_id and p.id = p_profile_id
      and (p.archived_at is not null) = archived
    for update of p,m;
  if not found then raise insufficient_privilege; end if;
  return item;
end;
$$;

create function public.update_elderly_profile(p_family_id uuid, p_profile_id uuid, p_patch jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare item public.elderly_family_profiles;
begin
  item := fam_private.eld_lock_profile(p_family_id,p_profile_id,false);
  item := fam_private.eld_validate(item,p_patch);
  update public.elderly_family_profiles set
    full_name=item.full_name, birth_date=item.birth_date, gender=item.gender,
    address=item.address, phone=item.phone, blood_type=item.blood_type,
    height_cm=item.height_cm, weight_kg=item.weight_kg, health_notes=item.health_notes
  where id=item.id;
end;
$$;

create function public.archive_elderly_profile(p_family_id uuid, p_profile_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform fam_private.eld_lock_profile(p_family_id,p_profile_id,false);
  update public.elderly_family_profiles set archived_at=clock_timestamp() where id=p_profile_id;
end;
$$;

create function public.restore_elderly_profile(p_family_id uuid, p_profile_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform fam_private.eld_lock_profile(p_family_id,p_profile_id,true);
  update public.elderly_family_profiles set archived_at=null where id=p_profile_id;
end;
$$;

revoke all on function fam_private.eld_visible(uuid),
  fam_private.eld_validate(public.elderly_family_profiles,jsonb),
  fam_private.eld_lock_profile(uuid,uuid,boolean)
  from public, anon, authenticated, service_role;
revoke all on function
  public.list_elderly_profiles(uuid),
  public.get_elderly_profile(uuid,uuid),
  public.create_elderly_profile(uuid,uuid,jsonb),
  public.update_elderly_profile(uuid,uuid,jsonb),
  public.archive_elderly_profile(uuid,uuid),
  public.restore_elderly_profile(uuid,uuid)
  from public, anon, service_role;
grant execute on function
  public.list_elderly_profiles(uuid),
  public.get_elderly_profile(uuid,uuid),
  public.create_elderly_profile(uuid,uuid,jsonb),
  public.update_elderly_profile(uuid,uuid,jsonb),
  public.archive_elderly_profile(uuid,uuid),
  public.restore_elderly_profile(uuid,uuid)
  to authenticated;
end;
$eld_profiles$;
