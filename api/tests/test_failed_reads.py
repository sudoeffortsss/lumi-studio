"""When the database cannot be read, the user hears that, and not something untrue."""

import pytest
from fastapi.testclient import TestClient

import api.services.template_manager as templates
from api.main import app
from api.services import credit_manager
from api.tests.conftest import LOOK, SELFIE, TEST_USER_ID


def no_answer(do):
    raise ConnectionError("the database did not answer")


@pytest.fixture
def phone(client):
    """Gets a 500 as an answer. `client` raises the error instead."""
    return TestClient(app, raise_server_exceptions=False)


def test_a_user_with_credits_is_not_told_to_pay(phone, generate_db, monkeypatch):
    monkeypatch.setattr(credit_manager, "unconfirmed_packs", lambda user_id: set())
    generate_db.tables["users"][0]["credit_balance"] = 50
    generate_db.once("select", "users", no_answer)
    assert phone.get("/api/entitlement").status_code == 500
    assert phone.get("/api/entitlement").json()["credit_balance"] == 50


def test_a_balance_nobody_could_read_is_not_zero(generate_db, monkeypatch):
    monkeypatch.setattr(credit_manager, "supabase_admin", generate_db)
    generate_db.tables["users"][0]["credit_balance"] = 20
    generate_db.once("select", "users", no_answer)
    with pytest.raises(ConnectionError):
        credit_manager.get_balance(TEST_USER_ID)
    assert credit_manager.get_balance(TEST_USER_ID) == 20


def test_a_look_is_not_made_from_another_prompt(phone, generate_db, model, monkeypatch):
    monkeypatch.delattr(templates.template_manager, "get_prompt_by_id")  # the stand-in's
    monkeypatch.setattr(templates, "supabase", generate_db)
    generate_db.tables["templates"][0]["ai_prompt"] = "champagne eyes"
    generate_db.once("select", "templates", lambda do: do())  # is there such a look
    generate_db.once("select", "templates", no_answer)  # its prompt

    def ask():
        body = {"user_image_path": SELFIE, "template_id": LOOK, "client_request_id": "one"}
        return phone.post("/api/generate", json=body).status_code

    assert ask() == 500
    assert model.calls == []
    assert generate_db.tables["users"][0]["trial_generations_used"] == 0
    assert ask() == 200
