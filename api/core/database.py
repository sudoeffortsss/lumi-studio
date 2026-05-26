'''
Shared Supabase client singletons.

`supabase`        — anon-key client, RLS-enforced. Used for read paths.
`supabase_admin`  — service-role client, bypasses RLS. Used for writes
                    (record_generation, sweeps, cron jobs).

Single instance per process so we don't spin up a fresh connection pool
on every request. Both wrap their own internal httpx.Client.

----- HTTP/1.1 enforcement (2026-05-25) -----

Why we force http2=False on every httpx.Client constructed in this
process: supabase-py's internal postgrest + storage clients hardcode
`http2=True` when building their httpx.Client (postgrest source line
~80; storage3 source line ~80). Under our threadpool concurrency
(`def` route handlers running in parallel via anyio), the multiplexed
HTTP/2 connection to PostgREST hit `RemoteProtocolError: Server
disconnected` on a regular basis — Supabase's edge would close an idle
keepalive connection, the local pool didn't know, and the next request
on that connection died. With HTTP/2's stream multiplexing, ONE dead
connection takes down EVERY in-flight stream on it at once. That's
what produced the "Wardrobe goes empty on rapid generate" bug: a batch
of requests sharing one HTTP/2 connection all failed together; one of
them was `GET /api/generations`, and its handler (incorrectly, since
fixed) translated the failure into `return []` → client wiped its
Wardrobe.

The cleanest community-recommended fix (supabase-py issues #573 /
upstream guidance) is to use HTTP/1.1 for server-side calls. supabase-
py's `ClientOptions` doesn't expose `http2`, and both postgrest and
storage3 construct their own internal httpx.Clients, so we patch
`httpx.Client.__init__` at module load to coerce `http2=False`. This
runs ONCE before the supabase clients are created below, and stays in
effect for the process lifetime. It's confined: our backend uses httpx
ONLY via supabase-py (the `requests` package is a separate library,
unaffected).

HTTP/1.1 trades multiplexing for isolation: each request gets its own
connection from the pool; one stale connection failure affects only
that one request, and httpx auto-retries connection-level failures.
'''
import httpx

# Force HTTP/1.1 on every httpx Client constructed in this process —
# both sync and async classes. See module-header comment for the full
# rationale. Patching both is defensive: we don't currently use async
# httpx paths (all handlers are sync `def`), but covering the async
# class costs nothing and means a future async caller can't silently
# regress to HTTP/2.
_orig_httpx_client_init = httpx.Client.__init__
_orig_httpx_async_client_init = httpx.AsyncClient.__init__


def _force_http11_sync_init(self, *args, **kwargs):
    kwargs["http2"] = False
    return _orig_httpx_client_init(self, *args, **kwargs)


def _force_http11_async_init(self, *args, **kwargs):
    kwargs["http2"] = False
    return _orig_httpx_async_client_init(self, *args, **kwargs)


httpx.Client.__init__ = _force_http11_sync_init  # type: ignore[method-assign]
httpx.AsyncClient.__init__ = _force_http11_async_init  # type: ignore[method-assign]


# Imports of supabase MUST come AFTER the patch above so the internal
# httpx.Clients supabase constructs are HTTP/1.1.
from supabase import create_client, Client  # noqa: E402
from api.core.config import settings  # noqa: E402

# Anon-key client — RLS-enforced. Used for API request paths.
supabase: Client = create_client(settings.SUPABASE_URL, settings.SUPABASE_KEY)

# Service-role client — bypasses RLS. Used for backend tasks
# (record_generation, sync_sephora, account-delete sweeps).
supabase_admin: Client | None = None
if settings.SUPABASE_SERVICE_ROLE_KEY:
    supabase_admin = create_client(
        settings.SUPABASE_URL, settings.SUPABASE_SERVICE_ROLE_KEY
    )
