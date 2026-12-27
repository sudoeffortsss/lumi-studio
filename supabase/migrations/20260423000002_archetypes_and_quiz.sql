-- archetypes_and_quiz.sql
-- PSR-specific tables added on top of the base schema.
--
--   archetype_bundles  — 8 PSR octant bundles, FK'd to templates.id for prompt.
--                        This is the Flutter app's remote content overlay.
--   quiz_results       — persisted PSR quiz history (replaces ResultsStore).

-- ──────────────────────────────────────────────────────────
-- archetype_bundles — keyed by psr_<P><S><R>. ID is immutable PK across
-- users and time; every other column is content that hot-updates from
-- the pipeline.
-- ──────────────────────────────────────────────────────────
create table if not exists public.archetype_bundles (
  id              text primary key,
  schema_version  integer not null default 1,
  title           text not null,
  subtitle        text not null,
  about_you       text not null,
  focus           jsonb not null default '[]'::jsonb,   -- list<{icon,label,detail}>
  picks           jsonb not null default '[]'::jsonb,   -- list<Pick>
  template_id     text references public.templates(id) on delete set null,
  image_prompt    text not null default '',             -- fallback if template_id is null
  updated_at      timestamptz not null default now()
);

alter table public.archetype_bundles enable row level security;
create policy "archetype_bundles public read" on public.archetype_bundles
  for select using (true);

-- ──────────────────────────────────────────────────────────
-- quiz_results — one row per completed PSR quiz.
-- Maps 1:1 onto lib/app/models/persona_result.dart.
-- ──────────────────────────────────────────────────────────
create table if not exists public.quiz_results (
  id            uuid primary key default gen_random_uuid(),
  user_id       uuid not null references public.users(id) on delete cascade,
  archetype_id  text not null references public.archetype_bundles(id) on delete restrict,
  presence      double precision not null check (presence between 0 and 1),
  softness      double precision not null check (softness between 0 and 1),
  refinement    double precision not null check (refinement between 0 and 1),
  taken_at      timestamptz not null default now()
);

create index if not exists quiz_results_user_idx
  on public.quiz_results(user_id, taken_at desc);

alter table public.quiz_results enable row level security;
create policy "quiz_results own rows" on public.quiz_results
  for all using (auth.uid() = user_id);

-- ──────────────────────────────────────────────────────────
-- generations.archetype_id → archetype_bundles.id (soft FK; the column
-- already exists from base_schema but wasn't constrained there so this
-- migration stays non-destructive if generations has rows).
-- ──────────────────────────────────────────────────────────
do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'generations_archetype_id_fkey'
  ) then
    alter table public.generations
      add constraint generations_archetype_id_fkey
      foreign key (archetype_id) references public.archetype_bundles(id)
      on delete set null;
  end if;
end $$;
