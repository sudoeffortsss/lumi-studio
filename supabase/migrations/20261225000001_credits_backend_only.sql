-- Only the backend may change credits. See docs/findings.md F12.
--
-- These functions take the user id and the amount as arguments and run with
-- their owner's rights. Three were granted to every signed-in user, and
-- Postgres lets everyone call a new function anyway. The backend calls them
-- with the service role, which keeps its own grant.
revoke execute on function public.grant_user_credits(
  uuid, text, text, int, text, text, timestamptz
) from public, anon, authenticated;

revoke execute on function public.consume_user_credit(uuid, int)
  from public, anon, authenticated;

revoke execute on function public.grant_feedback_bonus(uuid, jsonb, text, integer)
  from public, anon, authenticated;

revoke execute on function public.increment_usage(text)
  from public, anon, authenticated;

-- increment_usage never had a grant of its own.
grant execute on function public.increment_usage(text) to service_role;

-- A signed-in user could rewrite every column of their own row, the credit
-- balance included. The app only ever writes through the backend.
drop policy if exists "users update own" on public.users;
