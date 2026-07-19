-- In-trial feedback survey: a ONE-TIME +2 free-generation grant for
-- completing the detailed dissatisfaction survey.
--
-- Design invariant: entitlement_manager.TRIAL_GEN_CAP stays the single
-- source of truth for the BASE lifetime trial (currently 4). This bonus
-- is ORTHOGONAL and ADDITIVE — can_generate computes the effective trial
-- allowance as TRIAL_GEN_CAP + feedback_bonus_gens, so the base cap is
-- never mutated and the two concerns stay independently auditable.
--
-- "Once per user" is enforced atomically by grant_feedback_bonus (row
-- lock on users), NOT in Python — a double-submit race must not double
-- the grant (this hands out free generations).

alter table public.users
  add column if not exists feedback_bonus_gens   integer     not null default 0,
  add column if not exists feedback_submitted_at timestamptz;

-- One row per submission. We keep the raw answers of EVERY submission
-- for product analytics even though only the first grants the bonus
-- (granted_bonus records which one paid out).
create table if not exists public.feedback_submissions (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references public.users(id) on delete cascade,
  answers       jsonb not null default '{}'::jsonb,
  message       text,
  granted_bonus boolean not null default false,
  created_at    timestamptz not null default now()
);

create index if not exists feedback_submissions_user_idx
  on public.feedback_submissions (user_id, created_at desc);

alter table public.feedback_submissions enable row level security;

-- Client submits via POST /api/feedback (service role), so these
-- own-row policies are defense-in-depth for any direct-SDK access,
-- consistent with the rest of the schema being RLS-enabled.
drop policy if exists feedback_insert_own on public.feedback_submissions;
create policy feedback_insert_own on public.feedback_submissions
  for insert with check (auth.uid() = user_id);

drop policy if exists feedback_select_own on public.feedback_submissions;
create policy feedback_select_own on public.feedback_submissions
  for select using (auth.uid() = user_id);

-- Atomic one-time grant. Locks the users row so concurrent submits
-- cannot both pass the "not yet submitted" check. Always records the
-- submission; only the FIRST flips feedback_submitted_at and adds the
-- bonus. Returns the bonus gens granted (p_bonus first time, 0 after).
create or replace function public.grant_feedback_bonus(
  p_user_id uuid,
  p_answers jsonb,
  p_message text,
  p_bonus   integer default 2
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_already timestamptz;
  v_granted integer := 0;
begin
  select feedback_submitted_at
    into v_already
    from public.users
    where id = p_user_id
    for update;

  if v_already is null then
    update public.users
      set feedback_submitted_at = now(),
          feedback_bonus_gens   = feedback_bonus_gens + p_bonus
      where id = p_user_id;
    v_granted := p_bonus;
  end if;

  insert into public.feedback_submissions (user_id, answers, message, granted_bonus)
    values (p_user_id, coalesce(p_answers, '{}'::jsonb), p_message, v_granted > 0);

  return v_granted;
end;
$$;
