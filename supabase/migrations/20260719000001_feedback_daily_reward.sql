-- Feedback survey re-scope (2026-07-21): the reward model is now a
-- SINGLE one-time grant, and a second lightweight "quick feedback"
-- surface is added on the result page that never grants anything.
--
-- REWARD MODEL (authoritative):
--   Completing the FULL survey for the FIRST time grants +10 free
--   generations, ONCE per user. The grant lands in
--   users.feedback_bonus_gens (the additive trial extension:
--   can_generate = TRIAL_GEN_CAP + feedback_bonus_gens), never in
--   credit_balance. Gated on users.feedback_submitted_at IS NULL under
--   a row lock, so a retried first submission cannot double-grant.
--
-- There is NO daily reward. The earlier draft of this migration
-- implemented a repeatable once-per-UTC-day grant with a lifetime cap,
-- a substantive-message test, a rate limit, and the supporting columns
-- (feedback_last_reward_day, feedback_reward_days_total, reward_day,
-- message_norm_hash). All of that is removed: this file never adds
-- those columns, and the RPC is a plain one-time latch.
--
-- feedback_bonus_gens is trial-only and never reconciled against
-- credit_pack_purchases, so minting it cannot corrupt paid PAYG
-- accounting and introduces no 4th consumption bucket.
--
-- Migration 20260718000001 (already applied) created feedback_bonus_gens,
-- feedback_submitted_at, and the feedback_submissions table with a
-- (uuid, jsonb, text, integer) -> integer grant_feedback_bonus. This
-- migration evolves that in place.

-- ---------------------------------------------------------------------
-- 1. Schema: kind + quick-feedback context columns
-- ---------------------------------------------------------------------
-- kind distinguishes the two surfaces sharing this table:
--   'survey' : the full survey (the only surface that can grant)
--   'quick'  : the result-page thumbs/comment capsule (never grants,
--              never touches feedback_submitted_at)
alter table public.feedback_submissions
  add column if not exists kind          text not null default 'survey',
  add column if not exists template_id   text,
  add column if not exists generation_id text,
  add column if not exists sentiment     text;

alter table public.feedback_submissions
  drop constraint if exists feedback_submissions_kind_chk;
alter table public.feedback_submissions
  add constraint feedback_submissions_kind_chk
    check (kind in ('survey', 'quick'));

alter table public.feedback_submissions
  drop constraint if exists feedback_submissions_sentiment_chk;
alter table public.feedback_submissions
  add constraint feedback_submissions_sentiment_chk
    check (sentiment is null or sentiment in ('up', 'down'));

comment on column public.feedback_submissions.kind is
  'survey = full survey (grant-eligible); quick = result-page capsule (never grants).';
comment on column public.feedback_submissions.template_id is
  'Quick-feedback context: the look the user was viewing. Null for survey rows.';
comment on column public.feedback_submissions.generation_id is
  'Quick-feedback context: the generation the user was reacting to. Null for survey rows.';
comment on column public.feedback_submissions.sentiment is
  'Quick-feedback thumbs signal: up | down. Null for survey rows. Never overloads generations.is_favorite (portfolio save stays separate).';

-- ---------------------------------------------------------------------
-- 2. grant_feedback_bonus: one-time +10 latch
-- ---------------------------------------------------------------------
-- Return type changes integer -> record (granted, reason), so the old
-- signature is dropped rather than replaced in place.
--
-- REASON VOCABULARY (exhaustive; the client switches on these):
--   granted           first-ever submission: +p_bonus minted, latch set
--   already_submitted the user already completed the survey; grant nothing
--   unknown_user      no users row for p_user_id (internal error state)
--
-- Idempotency: the "feedback_submitted_at IS NULL" check runs inside the
-- `for update` row lock, so a retried first-submission POST that races
-- another finds the latch already set and returns already_submitted.
drop function if exists public.grant_feedback_bonus(uuid, jsonb, text, integer);

create or replace function public.grant_feedback_bonus(
  p_user_id uuid,
  p_answers jsonb,
  p_message text,
  p_bonus   integer default 10
)
returns table (granted integer, reason text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_already timestamptz;
  v_granted integer := 0;
  v_reason  text;
begin
  -- Critical section: the latch check + grant run under this row lock.
  select feedback_submitted_at
    into v_already
    from public.users
    where id = p_user_id
    for update;

  if not found then
    -- No row to latch against; nothing evaluated, nothing written.
    return query select 0, 'unknown_user'::text;
    return;
  end if;

  if v_already is null then
    update public.users
      set feedback_submitted_at = now(),
          feedback_bonus_gens   = feedback_bonus_gens + p_bonus
      where id = p_user_id;
    v_granted := p_bonus;
    v_reason  := 'granted';
  else
    v_reason := 'already_submitted';
  end if;

  -- Always record the survey submission for analytics, whether or not
  -- it paid out. granted_bonus flags the one that minted the bonus.
  insert into public.feedback_submissions (user_id, kind, answers, message, granted_bonus)
    values (p_user_id, 'survey', coalesce(p_answers, '{}'::jsonb), p_message, v_granted > 0);

  return query select v_granted, v_reason;
end;
$$;

grant execute on function public.grant_feedback_bonus(uuid, jsonb, text, integer)
  to authenticated, service_role;
