-- Soft-delete for generations (2026-07-07).
--
-- User-facing "delete" now stamps deleted_at instead of dropping the
-- row and its result image. Why: a hard delete lost which template and
-- which input had made the looks people threw away. The client never
-- sees soft-deleted rows: every read path filters `deleted_at is null`.
--
-- Deleting the account still removes everything: it cascades through
-- public.users to generations, and the storage sweep removes every
-- object under <user_id>/ in both buckets, soft-deleted ones included.
alter table public.generations
  add column if not exists deleted_at timestamptz;

create index if not exists generations_live_idx
  on public.generations(user_id, created_at desc)
  where deleted_at is null;
