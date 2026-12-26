-- One row for each look that is being made right now. See docs/findings.md F7.
--
-- The app can send the same request twice: the connection drops after the request
-- arrived, and the phone sends it again. The first copy writes a row here. The
-- second one finds it, waits, and gets the same look. The row goes when the work
-- ends, and one left behind by a server that died is taken over.
create table public.generation_requests (
  user_id           uuid        not null references public.users(id) on delete cascade,
  client_request_id text        not null,
  started_at        timestamptz not null default now(),
  primary key (user_id, client_request_id)
);

-- No policy on purpose. Only the backend's service role can read or write this.
alter table public.generation_requests enable row level security;
