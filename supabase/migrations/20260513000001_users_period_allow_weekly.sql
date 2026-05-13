-- Allow 'weekly' in the users.subscription_period check constraint.
--
-- The 2026-05-03 base subscription migration only listed
-- ('monthly', 'yearly') — pre-dates the weekly tier. The V1 trial
-- + RC sync code in `entitlement_manager.py` + the sync writeback
-- in `subscription_manager.py` both expect 'weekly' as a valid
-- value (daily cap=10 / period cap=35). Without weekly in the
-- check list, every weekly sync silently fails the UPDATE with
-- 23514 (check constraint violation), leaving
-- subscription_period=NULL → entitlement_manager falls back to
-- the monthly defaults → users hit a 7/day cap they shouldn't.
--
-- Drop + re-add the constraint with the expanded list (PG has no
-- in-place ALTER CONSTRAINT). NULL stays valid (non-subscribers).

alter table public.users
  drop constraint if exists users_subscription_period_check;

alter table public.users
  add constraint users_subscription_period_check
    check (
      subscription_period is null
      or subscription_period in ('weekly', 'monthly', 'yearly')
    );
