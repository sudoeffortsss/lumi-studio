"""What would go wrong without a sign has to stop the server when it starts."""

import pytest

import api.admin_tools.sync_sephora as sync_sephora
from api.core.config import Settings, settings

KEYS = {
    "_env_file": None,
    "SUPABASE_URL": "https://test.supabase.co",
    "SUPABASE_SERVICE_ROLE_KEY": "key",
}


@pytest.mark.parametrize("flag", ["MOCK_AI", "BYPASS_CREDITS"])
def test_a_dev_flag_stops_the_server_on_cloud_run(monkeypatch, flag):
    flags = {"MOCK_AI": False, "BYPASS_CREDITS": False, flag: True}
    assert Settings(**KEYS, **flags)  # on a laptop it is fine
    monkeypatch.setenv("K_SERVICE", "the-api")
    with pytest.raises(ValueError, match="must be off on Cloud Run"):
        Settings(**KEYS, **flags)
    assert Settings(**KEYS, **{**flags, flag: False})


def test_a_missing_service_key_stops_the_server(monkeypatch):
    """Every read and write needs it."""
    monkeypatch.delenv("SUPABASE_SERVICE_ROLE_KEY")
    with pytest.raises(ValueError, match="SUPABASE_SERVICE_ROLE_KEY"):
        Settings(**{**KEYS, "SUPABASE_SERVICE_ROLE_KEY": None})


def test_the_daily_sync_runs_only_with_its_token(client, monkeypatch):
    """It was read from the environment alone, so the one in api/.env did nothing."""
    runs = []
    monkeypatch.setattr(sync_sephora, "fetch_and_sync_products", lambda: runs.append(1))

    def ask(token):
        return client.post("/admin/sync-sephora", headers={"X-Cron-Token": token}).status_code

    monkeypatch.setattr(settings, "CRON_TOKEN", None)
    assert ask("") == 403
    monkeypatch.setattr(settings, "CRON_TOKEN", "the token")
    assert ask("") == ask("another") == 403
    assert runs == []
    assert ask("the token") == 200
    assert runs == [1]
