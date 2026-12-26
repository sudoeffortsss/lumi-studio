"""The development flags must not reach users: every answer would still be a 200."""

import pytest

from api.core.config import Settings

KEYS = {"_env_file": None, "SUPABASE_URL": "https://test.supabase.co", "SUPABASE_KEY": "key"}


@pytest.mark.parametrize("flag", ["MOCK_AI", "BYPASS_CREDITS"])
def test_a_dev_flag_stops_the_server_on_cloud_run(monkeypatch, flag):
    flags = {"MOCK_AI": False, "BYPASS_CREDITS": False, flag: True}
    assert Settings(**KEYS, **flags)  # on a laptop it is fine
    monkeypatch.setenv("K_SERVICE", "the-api")
    with pytest.raises(ValueError, match="must be off on Cloud Run"):
        Settings(**KEYS, **flags)
    assert Settings(**KEYS, **{**flags, flag: False})
