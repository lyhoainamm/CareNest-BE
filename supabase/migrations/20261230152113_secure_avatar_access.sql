-- Content is served only by elderly-avatar. Restrictive guards also cover
-- unrelated permissive grants. Unknown operations must fail closed.
do $migration$
begin
  create function fam_private.eld_avatar_owner(object_name text)
  returns boolean language sql stable security definer set search_path = '' as $$
    select exists (
      select from public.family_members m
      where m.family_id::text = split_part(object_name,'/',1)
        and m.user_id = auth.uid() and m.left_at is null and m.role = 'owner'
    )
  $$;
  revoke all on function fam_private.eld_avatar_owner(text) from public,anon,service_role;
  grant execute on function fam_private.eld_avatar_owner(text) to authenticated;

  alter policy eld_avatar_select_guard on storage.objects
    using (case when bucket_id = 'elderly-avatars' then
      storage.allow_any_operation(array['storage.object.list','storage.object.delete_many'])
      and fam_private.eld_avatar_access(name,'read')
      and fam_private.eld_avatar_owner(name)
    else true end);

  alter policy eld_avatar_insert_guard on storage.objects
    with check (case when bucket_id = 'elderly-avatars' then
      storage.allow_only_operation('storage.object.upload')
      and fam_private.eld_avatar_access(name,'insert')
    else true end);

  alter policy eld_avatar_delete_guard on storage.objects
    using (case when bucket_id = 'elderly-avatars' then
      storage.allow_only_operation('storage.object.delete_many')
      and fam_private.eld_avatar_access(name,'delete')
    else true end);
end;
$migration$;
