"""A look is only ever made from the caller's own photo.

The request names a file, and the backend reads it with a key that opens every folder.
So the backend has to check whose file it is. It used to take any path.
"""

import pytest

from api.tests.conftest import LOOK, TEST_USER_ID

THEIRS = "somebody-else/selfie.jpg"


@pytest.mark.parametrize(
    "path",
    [
        THEIRS,
        f"{TEST_USER_ID}/../{THEIRS}",
        f"{TEST_USER_ID}/..%2F{THEIRS.replace('/', '%2F')}",  # the storage library decodes it
        f"{TEST_USER_ID}/deeper/selfie.jpg",
        f"{TEST_USER_ID}-2/selfie.jpg",
        f"{TEST_USER_ID}/",
        "selfie.jpg",
        "",
    ],
)
def test_no_look_from_a_file_outside_the_callers_folder(client, generate_db, model, path):
    db = generate_db
    db.storage.buckets["user_uploads"][path] = b"not yours"
    answer = client.post("/api/generate", json={"user_image_path": path, "template_id": LOOK})
    assert answer.status_code == 403
    assert model.calls == [] and db.tables["generations"] == []
