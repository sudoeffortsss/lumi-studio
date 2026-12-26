"""A request that cannot be read is a 422, whatever is in it."""


def test_bytes_that_are_not_text(client):
    """FastAPI repeats what was sent in its answer. It could not repeat these, which was a 500."""
    answer = client.post("/api/generate", content=b"\xff\xfe")
    assert answer.status_code == 422
    [wrong] = answer.json()["detail"]
    assert set(wrong) == {"loc", "msg", "type"}
