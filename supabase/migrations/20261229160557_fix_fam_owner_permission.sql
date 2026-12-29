-- The deferred trigger can fire after the RPC has returned to authenticated.
-- Keep the row lock and invariant check under the trusted table owner's rights.
alter function public.fam_require_owner() owner to postgres;
alter function public.fam_require_owner() set search_path = '';
revoke all on function public.fam_require_owner() from public, anon, authenticated, service_role;
alter function public.fam_require_owner() security definer;
