import os
import sys
from pathlib import Path
import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from casecraft import create_app
from casecraft.models import db


@pytest.fixture()
def app():
    from sqlalchemy.engine import make_url

    database = make_url(os.environ["TEST_DATABASE_URL"]).database or ""
    if not database.endswith("_test"):
        raise RuntimeError(
            "Tests require a disposable database whose name ends with _test."
        )
    key = Ed25519PrivateKey.generate()
    app = create_app(
        {
            "TESTING": True,
            "SECRET_KEY": "test-only-key-never-production-123456789",
            "SQLALCHEMY_DATABASE_URI": os.environ["TEST_DATABASE_URL"],
            "WTF_CSRF_ENABLED": False,
            "RATELIMIT_ENABLED": False,
            "MAIL_MODE": "memory",
            "ENTITLEMENT_PRIVATE_KEY": key,
            "PUBLIC_URL": "http://localhost",
            "APP_ENV": "testing",
        }
    )
    with app.app_context():
        db.drop_all()
        db.create_all()
    yield app
    with app.app_context():
        db.session.remove()
        db.drop_all()


@pytest.fixture()
def client(app):
    return app.test_client()


@pytest.fixture()
def member(client, app):
    password = "A-strong-test-password-123"
    client.post(
        "/api/v1/auth/register",
        json={"email": "lawyer@example.com", "password": password},
    )
    token = app.extensions["outbox"][-1]["token"]
    assert (
        client.post("/api/v1/auth/verify-email", json={"token": token}).status_code
        == 200
    )
    response = client.post(
        "/api/v1/auth/login", json={"email": "lawyer@example.com", "password": password}
    )
    assert response.status_code == 200
    body = response.get_json()
    return {"Authorization": "Bearer " + body["token"]}, body["user"]["id"]
