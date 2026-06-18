-- Idempotency key for POST /api/generate.
--
-- Lets the backend return the EXISTING generation (and skip re-charging the
-- trial/credit/period counter) when the same client request is replayed —
-- a network retry, proxy replay, or a client re-tap. The client also guards
-- (per-screen debounce + a store-level in-flight guard + no POST-timeout
-- retry), but this is the server-side at-most-once-charge guarantee.
--
-- Nullable so legacy clients that don't send it keep working; the partial
-- unique index only constrains non-null values, scoped per user.
alter table public.generations
  add column if not exists client_request_id text;

create unique index if not exists generations_user_client_request_idx
  on public.generations (user_id, client_request_id)
  where client_request_id is not null;
