"""Many looks at once must not keep the other requests waiting.

A look keeps its thread until the model has answered, 10 to 30 seconds. All endpoints
shared one pool of 40 threads, so with 40 looks being made everything else had to wait
until one was finished.
"""

from concurrent.futures import ThreadPoolExecutor

from anyio.to_thread import current_default_thread_limiter

import api.routes.generate as generate
from api.tests.conftest import LOOK, SELFIE


def test_the_app_still_answers_while_the_model_does_not(client, generate_db, model, monkeypatch):
    monkeypatch.setattr(generate.settings, "BYPASS_CREDITS", True)  # one user asks for them all
    model.holds = True
    shared = int(client.portal.call(current_default_thread_limiter).total_tokens)  # 40 so far

    def ask_for_a_look(number):
        body = {"user_image_path": SELFIE, "template_id": LOOK, "client_request_id": str(number)}
        return client.post("/api/generate", json=body)

    with ThreadPoolExecutor(shared + 1) as phones:
        looks = [phones.submit(ask_for_a_look, n) for n in range(shared)]
        try:
            for _ in looks:
                model.next_call()
            answer = phones.submit(client.get, "/health").result(timeout=2)
            assert answer.status_code == 200
            assert not any(look.done() for look in looks)
        finally:
            model.holds = False
            for call in model.calls:
                call.go_on.set()
        assert {look.result().status_code for look in looks} == {200}
