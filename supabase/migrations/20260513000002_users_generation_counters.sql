-- Add cached generation counters on public.users for fast BI /
-- analytics reads without scanning the generations table every time.
--
-- Why cached + why on users:
--   - P50/P90/P95 dashboards want a single SELECT against users
--     (one row per user) instead of a GROUP BY across millions of
--     generation rows.
--   - "What did this user do today" lookups stay millisecond-fast
--     regardless of generation-row volume.
--
-- These columns are PURE ANALYTICS — they're maintained by
-- record_generation alongside the existing period_generations bump
-- and may drift slightly if record_generation throws after a
-- generation row is written. Cap-enforcement code path
-- (_count_today_generations) continues to use the canonical
-- generations head-count, which is race-free per row insert.
--
-- Reset rule for daily_generations: handled lazily in
-- record_generation — when the previous last_generation_at falls
-- on a different UTC date than now(), reset to 1 instead of
-- incrementing. No cron required.

alter table public.users
  add column if not exists daily_generations  integer     not null default 0,
  add column if not exists total_generations  integer     not null default 0,
  add column if not exists last_generation_at timestamptz;

-- One-time backfill from generations.
update public.users u
set
  total_generations  = coalesce(g.total, 0),
  daily_generations  = coalesce(g.today, 0),
  last_generation_at = g.latest
from (
  select
    user_id,
    count(*)                                         as total,
    count(*) filter (
      where created_at >= date_trunc('day', (now() at time zone 'UTC'))
    )                                                as today,
    max(created_at)                                  as latest
  from public.generations
  group by user_id
) g
where u.id = g.user_id;

-- Index for "users who generated recently" / DAU / WAU rollups.
create index if not exists users_last_generation_at_idx
  on public.users (last_generation_at)
  where last_generation_at is not null;
