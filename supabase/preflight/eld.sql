-- Both counts must be zero. Run read-only before applying ELD.2.
select count(*) as conflicting_accounts
from (
  select user_id from public.family_members
  where left_at is null
  group by user_id
  having count(*) > 1 and bool_or(role = 'elderly')
) conflicts;

select count(*) as legacy_profile_invitations
from public.family_invitations where elderly_profile_id is not null;
