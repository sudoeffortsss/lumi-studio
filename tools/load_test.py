"""What does everybody else notice while many looks are being made at once?

    make load-test                                 60 looks, about a minute
    .venv/bin/python tools/load_test.py 38 40 80   other numbers

That many looks are asked for within one second. Until the first can be ready, the app is
opened every fifth of a second, which is six reads. The first screen waits only for the
profile, and for no more than three seconds on a phone that knows its user. The app asks
for the profile a moment before the rest (app/lib/main.dart), here all six go at once.

Each number runs twice: with looks on the 40 threads that all endpoints share, as it was
until December 2026, and on threads of their own, as in api/routes/generate.py.

Real: the whole backend, in one uvicorn process as in api/Dockerfile, and the library
that talks to the model.

Made up, so that it runs on one machine, without accounts and without cost:

    the model      a small server that waits 15 seconds and sends a picture of 2 MB
    the database   the in-memory one of the tests, with 0.03 seconds for each question
    the storage    the same, with 0.1 seconds for each photo. It keeps no uploads.
    the account    whatever the token says. No signature is checked.
    the network    none. And only one server, where Cloud Run would add more.

So the seconds are not those of production. What carries over: it goes wrong at about 40
looks, a few earlier with a slower database, and it is everybody else who has to wait. The
memory of equal runs can differ by 100 MB. Nothing else should run on the machine meanwhile.
"""

from __future__ import annotations

import asyncio
import base64
import io
import json
import os
import resource
import signal
import socket
import statistics
import subprocess
import sys
import tempfile
import time
from contextlib import contextmanager, suppress
from pathlib import Path
from types import SimpleNamespace as Box

import httpx

MODEL_TAKES = 15.0
QUESTION_TAKES = 0.03
PHOTO_TAKES = 0.1
APP_GIVES_UP = 10.0  # on one of its three tries, app/lib/app/data/api_client.dart

OPENING_THE_APP = (
    "/api/profile",  # the only one that the first screen waits for
    "/api/archetype-bundles",
    "/api/templates",
    "/api/quiz-results",
    "/api/generations",
    "/api/entitlement",
)
HERE = Path(__file__).resolve().parent
LOG = Path(tempfile.gettempdir()) / "lumi-load-test.log"

# None of them leads out of this machine, whatever api/.env says.
SETTINGS = {
    "PYTHONPATH": str(HERE.parent),
    "SUPABASE_URL": "https://nowhere.invalid",
    "SUPABASE_SERVICE_ROLE_KEY": "none",
    "GOOGLE_API_KEY": "none",
    "REVENUECAT_SECRET_KEY": "",
    "MOCK_AI": "false",
    "BYPASS_CREDITS": "false",
    "NO_PROXY": "*",
    "no_proxy": "*",
}


# ---------- the two servers. uvicorn starts each in a process of its own ----------


def backend():
    """The real one. What lies outside of it is exchanged before anything takes hold of it."""
    import api.core.database as database

    database.supabase_admin = made_up_database()

    from fastapi import Security

    import api.routes.generate as generate
    from api.auth.security import UserPayload, get_current_user, security
    from api.main import app

    app.dependency_overrides[get_current_user] = lambda token=Security(security): UserPayload(
        id=token.credentials
    )
    if os.environ["LOOKS_ON"] == "shared":
        generate._threads_for_looks = None  # AnyIO then takes the 40 that all share
    return app


def made_up_database():
    from api.tests.memory_db import MemoryDB, MemoryStorage, Query

    class SlowQuery(Query):
        def execute(self):
            time.sleep(QUESTION_TAKES)
            return super().execute()

    class SlowDB(MemoryDB):
        def table(self, name):
            return SlowQuery(self, name)

    class SlowStorage(MemoryStorage):
        def from_(self, name):
            photos, bucket = self.buckets[name], super().from_(name)

            def download(path):
                time.sleep(PHOTO_TAKES)
                return bytes(bytearray(photos[path]))  # a copy, as if it had travelled

            def upload(path, file, file_options=None):
                time.sleep(PHOTO_TAKES)
                photos[path] = b""  # the real storage is not in the memory of this process

            bucket.download, bucket.upload = download, upload
            return bucket

    people = [f"person-{n}" for n in range(1000)]
    trial = {"trial_started_at": "2026-05-12T00:00:00+00:00", "trial_generations_used": 0}
    counters = {"total_generations": 0, "period_generations": 0}
    selfie = picture(1200, 1600, "JPEG", noise=20)
    database = SlowDB(
        users=[{"id": person, **trial, **counters} for person in people],
        templates=[{"id": "a-look", "archetype_id": "psr_hlh", "ai_prompt": "a prompt"}],
        archetype_bundles=[{"id": "psr_hlh", "primary_template_id": "a-look"}],
        generations=[],
        generation_requests=[],
        products=[],
        quiz_results=[],
        credit_pack_reports=[],
    )
    selfies = {f"{person}/selfie.jpg": selfie for person in people}
    database.storage = SlowStorage(user_uploads=selfies, generations={})
    return database


def model():
    """Takes a request, waits, and answers the way Gemini does."""
    from starlette.applications import Starlette
    from starlette.responses import Response
    from starlette.routing import Route

    data = base64.b64encode(picture(896, 1200, "PNG", noise=4)).decode()
    parts = [{"inlineData": {"mimeType": "image/png", "data": data}}]
    answer = json.dumps({"candidates": [{"content": {"role": "model", "parts": parts}}]})

    async def generate_content(request):
        await request.body()
        await asyncio.sleep(MODEL_TAKES)
        return Response(answer, media_type="application/json")

    return Starlette(routes=[Route("/{path:path}", generate_content, methods=["POST"])])


def picture(width: int, height: int, kind: str, noise: int) -> bytes:
    """Only noise. Anything plainer would weigh next to nothing."""
    from PIL import Image

    file = io.BytesIO()
    channels = [Image.effect_noise((width, height), noise) for _ in "RGB"]
    Image.merge("RGB", channels).save(file, kind)
    return file.getvalue()


# ---------- the phones ----------


@contextmanager
def running(name: str, port: int, **settings: str):
    """One of the two servers. How much memory it had is known when it has ended."""
    command = [sys.executable, "-m", "uvicorn", f"load_test:{name}", "--factory"]
    with LOG.open("a") as log:
        server = subprocess.Popen(
            [*command, "--workers", "1", "--host", "127.0.0.1", "--port", str(port)],
            cwd=HERE,
            env={**os.environ, **SETTINGS, **settings},
            stdout=log,
            stderr=log,
        )
    used = Box(memory=0)
    try:
        yield used
    finally:
        os.kill(server.pid, signal.SIGKILL)
        _, server.returncode, usage = os.wait4(server.pid, 0)  # wait(), and what it used
        # The most it ever had, in MB. macOS counts in bytes, Linux in kilobytes.
        used.memory = usage.ru_maxrss // (1024 * 1024 if sys.platform == "darwin" else 1024)


def two_free_ports() -> list[int]:
    probes = [socket.create_server(("127.0.0.1", 0)) for _ in range(2)]
    ports = [probe.getsockname()[1] for probe in probes]
    for probe in probes:
        probe.close()
    return ports


async def until_it_answers(phone: httpx.AsyncClient, port: int) -> None:
    for _ in range(300):
        with suppress(httpx.ConnectError):
            await phone.get(f"http://127.0.0.1:{port}/health")
            return
        await asyncio.sleep(0.1)
    raise SystemExit(f"a server did not start, see {LOG}")


async def measure(looks: int, threads: str) -> Box:
    # A plain kill ends this the way Ctrl-C does, so that no server stays behind.
    asyncio.get_running_loop().add_signal_handler(signal.SIGTERM, asyncio.current_task().cancel)
    seen = Box(looks=[], openings=[], refused=[])

    async def ask(person: int, method: str, path: str, **body) -> float:
        """How many seconds the answer took."""
        token = {"Authorization": f"Bearer person-{person}"}
        started = time.perf_counter()
        answer = await phone.request(method, path, headers=token, **body)
        if answer.status_code != 200:
            seen.refused.append(f"{answer.status_code} {path} {answer.text[:200]}")
        return time.perf_counter() - started

    async def make_a_look(person: int):
        await asyncio.sleep(person / looks)
        body = {
            "user_image_path": f"person-{person}/selfie.jpg",
            "template_id": "a-look",
            "client_request_id": f"request-{person}",
        }
        seen.looks.append(await ask(person, "POST", "/api/generate", json=body))

    async def open_the_app(person: int):
        reads = [ask(person, "GET", path) for path in OPENING_THE_APP]
        seen.openings.append(await asyncio.gather(*reads))

    model_port, port = two_free_ports()
    model_at = f"http://127.0.0.1:{model_port}"
    with (
        running("model", model_port),
        running("backend", port, LOOKS_ON=threads, GOOGLE_GEMINI_BASE_URL=model_at) as server,
    ):
        async with httpx.AsyncClient(
            base_url=f"http://127.0.0.1:{port}",
            timeout=None,
            # uvicorn hangs up after five quiet seconds. Two are safely before that.
            limits=httpx.Limits(max_connections=None, keepalive_expiry=2),
            trust_env=False,
        ) as phone:
            await until_it_answers(phone, model_port)
            await until_it_answers(phone, port)
            started = time.perf_counter()
            async with asyncio.TaskGroup() as going_on:
                for person in range(looks):
                    going_on.create_task(make_a_look(person))
                await asyncio.sleep(1.2)  # until all of them have been asked for
                person = 500  # none of those who wait for a look
                while time.perf_counter() - started < MODEL_TAKES:  # none can be ready yet
                    going_on.create_task(open_the_app(person))
                    person += 1
                    await asyncio.sleep(0.2)
    seen.memory = server.memory
    return seen


def main() -> int:
    # A request that waits is an open file, here and in the backend. macOS allows 256.
    _, most = resource.getrlimit(resource.RLIMIT_NOFILE)
    resource.setrlimit(resource.RLIMIT_NOFILE, (min(4096, most), most))
    LOG.write_text("")

    refused = []
    print("looks   on these  the profile         all six reads                  slowest  memory")
    print("at once threads   median   slowest    median   slowest   over 10 s   look     at most")
    for looks in [int(number) for number in sys.argv[1:]] or [60]:
        for threads in ("shared", "own"):
            seen = asyncio.run(measure(looks, threads))
            profile = [reads[0] for reads in seen.openings]
            last = [max(reads) for reads in seen.openings]
            late = sum(seconds > APP_GIVES_UP for seconds in last)
            print(
                f"{looks:<7} {threads:<6} "
                f"{statistics.median(profile):8.2f} s {max(profile):7.2f} s  "
                f"{statistics.median(last):7.2f} s {max(last):7.2f} s   {late:>2} of {len(last)}   "
                f"{max(seen.looks):5.1f} s  {seen.memory:>4} MB",
                flush=True,
            )
            refused += seen.refused
    if refused:
        print(f"\n{len(refused)} answers were not a 200, see {LOG}. The first: {refused[0]}")
    return bool(refused)


if __name__ == "__main__":
    sys.exit(main())
