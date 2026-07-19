-- Remote overlay for the in-trial feedback survey definition.
--
-- Why: the survey ships as a bundled asset (assets/feedback_survey.json)
-- so it renders offline and on first launch. But every copy/question
-- tweak would then require an App Store release. This table is the
-- authoritative override, mirroring the templates / archetype_bundles
-- arc: bundled JSON is boot-resilient fallback, the API row is truth.
--
-- Shape: the `definition` jsonb is the WHOLE survey document, byte-for-
-- byte the same shape the client bundles (intro / submitCta / questions[]
-- / finalBox, each string an {en, es} map). Keeping it one document
-- rather than normalized tables means adding a question or a locale
-- needs NO backend deploy and NO client change — the endpoint returns
-- the document verbatim and FeedbackSurvey.fromJson already parses it.
--
-- Editing flow: `python scripts/seed_feedback_survey.py` pushes the
-- bundled JSON up, or edit `definition` directly in the Supabase SQL
-- editor / dashboard. Changes are live on the next survey open.

create table if not exists public.feedback_surveys (
  id         text primary key default 'v1',
  definition jsonb       not null,
  is_active  boolean     not null default true,
  updated_at timestamptz not null default now()
);

create index if not exists feedback_surveys_active_idx
  on public.feedback_surveys (is_active, updated_at desc);

alter table public.feedback_surveys enable row level security;

-- Survey copy is not sensitive and is read through the backend (service
-- role, which bypasses RLS anyway). A permissive read policy keeps
-- direct-SDK reads working and matches the other content tables.
drop policy if exists feedback_surveys_read on public.feedback_surveys;
create policy feedback_surveys_read on public.feedback_surveys
  for select using (true);
