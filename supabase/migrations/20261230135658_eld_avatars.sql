-- Provision elderly-avatars privately via Storage API or Dashboard before use.
-- Limit 5242880 bytes; image/jpeg, image/png, image/webp. Never upsert.
do $avatars$
begin
create function fam_private.eld_avatar_path(path text)
returns boolean language sql immutable strict set search_path = '' as $$
  select path ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}[.](jpg|jpeg|png|webp)$'
$$;

create function public.get_elderly_avatar(p_family_id uuid,p_profile_id uuid)
returns text language sql stable security definer set search_path = '' as $$
  select photo_path from fam_private.eld_visible(p_family_id)
  where id=p_profile_id and archived_at is null
    and fam_private.eld_avatar_path(photo_path)
    and starts_with(photo_path,p_family_id||'/'||p_profile_id||'/')
$$;

-- NULL detaches. Return only the previous path eligible for Storage API cleanup.
create function public.set_elderly_avatar(p_family_id uuid,p_profile_id uuid,p_photo_path text)
returns text language plpgsql security definer set search_path = '' as $$
declare
  profile public.elderly_family_profiles;
begin
  profile := fam_private.eld_lock_profile(p_family_id,p_profile_id,false);
  if p_photo_path is not null and (
    not fam_private.eld_avatar_path(p_photo_path)
    or not starts_with(p_photo_path,p_family_id||'/'||p_profile_id||'/')
    or not exists (select from storage.objects
      where bucket_id='elderly-avatars' and name=p_photo_path)
  ) then raise insufficient_privilege; end if;
  if profile.photo_path is not distinct from p_photo_path then return null; end if;
  update public.elderly_family_profiles set photo_path=p_photo_path where id=p_profile_id;
  return profile.photo_path;
end;
$$;

-- Owners can inspect staged objects. Other readers only see the current image.
create function fam_private.eld_avatar_access(path text, action text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  family uuid;
  profile uuid;
  locked public.elderly_family_profiles;
begin
  if auth.uid() is null or not coalesce(fam_private.eld_avatar_path(path),false) then return false; end if;
  family := split_part(path,'/',1)::uuid;
  profile := split_part(path,'/',2)::uuid;
  if action='delete' then
    -- Serialize cleanup with attachment and recheck the path after waiting.
    locked := fam_private.eld_lock_profile(family,profile,false);
    return locked.photo_path is distinct from path;
  end if;
  return exists (
    select from fam_private.eld_visible(family) p
    join public.family_members m on m.family_id=p.family_id and m.user_id=auth.uid() and m.left_at is null
    where p.id=profile and p.archived_at is null and (
      (action='read' and (m.role='owner' or p.photo_path=path))
      or (action='insert' and m.role='owner' and p.photo_path is distinct from path)
    )
  );
exception when insufficient_privilege then return false;
end;
$$;

revoke all on function fam_private.eld_avatar_path(text),fam_private.eld_avatar_access(text,text),
  public.get_elderly_avatar(uuid,uuid),public.set_elderly_avatar(uuid,uuid,text)
  from public,anon,authenticated,service_role;
grant execute on function fam_private.eld_avatar_access(text,text),
  public.get_elderly_avatar(uuid,uuid),public.set_elderly_avatar(uuid,uuid,text)
  to authenticated;

-- Restrictive guards also cover broad permissive policies from other features.
create policy eld_avatar_no_anon on storage.objects as restrictive for all to anon
  using (bucket_id is distinct from 'elderly-avatars')
  with check (bucket_id is distinct from 'elderly-avatars');
create policy eld_avatar_no_update on storage.objects as restrictive for update to authenticated
  using (bucket_id is distinct from 'elderly-avatars')
  with check (bucket_id is distinct from 'elderly-avatars');
create policy eld_avatar_select on storage.objects for select to authenticated
  using (bucket_id='elderly-avatars');
create policy eld_avatar_select_guard on storage.objects as restrictive for select to authenticated
  using (case when bucket_id='elderly-avatars'
    then fam_private.eld_avatar_access(name,'read') else true end);
create policy eld_avatar_insert on storage.objects for insert to authenticated
  with check (bucket_id='elderly-avatars');
create policy eld_avatar_insert_guard on storage.objects as restrictive for insert to authenticated
  with check (case when bucket_id='elderly-avatars'
    then fam_private.eld_avatar_access(name,'insert') else true end);
create policy eld_avatar_delete on storage.objects for delete to authenticated
  using (bucket_id='elderly-avatars');
create policy eld_avatar_delete_guard on storage.objects as restrictive for delete to authenticated
  using (case when bucket_id='elderly-avatars'
    then fam_private.eld_avatar_access(name,'delete') else true end);
end;
$avatars$;
