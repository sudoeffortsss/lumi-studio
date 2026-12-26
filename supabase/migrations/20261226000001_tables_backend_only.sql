-- The app talks to the backend, and to storage for its own photos. It never touches a
-- table. These policies let its key do that anyway: read every prompt, read who owns
-- which referral code, and edit a look's row so that it points at any file, which the
-- backend then signs. See docs/findings.md F12.
drop policy if exists "users read own" on public.users;
drop policy if exists "templates public read" on public.templates;
drop policy if exists "products public read" on public.products;
drop policy if exists "generations own rows" on public.generations;
drop policy if exists "codes public read" on public.referral_codes;
drop policy if exists "codes insert own" on public.referral_codes;
drop policy if exists "archetype_bundles public read" on public.archetype_bundles;
drop policy if exists "quiz_results own rows" on public.quiz_results;
drop policy if exists "Users see own credit purchases" on public.credit_pack_purchases;
drop policy if exists feedback_insert_own on public.feedback_submissions;
drop policy if exists feedback_select_own on public.feedback_submissions;
drop policy if exists feedback_surveys_read on public.feedback_surveys;

-- Row level security stays on, and without a policy it lets nothing through. This takes
-- the rights away as well, on these tables and on the ones still to come.
revoke all on all tables in schema public from anon, authenticated;
alter default privileges in schema public revoke all on tables from anon, authenticated;
