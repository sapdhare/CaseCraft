from datetime import timedelta
import pyotp
from cryptography.fernet import Fernet
from casecraft.models import db, User, Subscription, AuditEvent, utcnow
from casecraft.security import password_hash


def test_store_purchase_idempotency_and_ownership(client, app, member, monkeypatch):
    headers, user_id = member
    verified = {
        "external_id": "verified-purchase",
        "product_id": "casecraft_monthly",
        "state": "active",
        "expires_at": utcnow() + timedelta(days=30),
        "owner": user_id,
        "reference": "sensitive-store-token",
    }
    monkeypatch.setattr("casecraft.billing.google_purchase", lambda token: verified)
    body = {
        "provider": "google",
        "product_id": "casecraft_monthly",
        "purchase_token": "verified-token",
    }
    for _ in range(2):
        assert (
            client.post(
                "/api/v1/purchases/verify", headers=headers, json=body
            ).status_code
            == 200
        )
    with app.app_context():
        records = db.session.execute(db.select(Subscription)).scalars().all()
        assert len(records) == 1
        assert "sensitive-store-token" not in records[0].purchase_reference
    verified["owner"] = "another-account"
    assert (
        client.post("/api/v1/purchases/verify", headers=headers, json=body).status_code
        == 403
    )
    verified["owner"] = user_id
    verified["state"] = "revoked"
    assert (
        client.post("/api/v1/purchases/verify", headers=headers, json=body).get_json()[
            "payload"
        ]["can_edit"]
        is False
    )


def test_webhooks_without_provider_setup_never_accept_untrusted_payloads(client):
    assert (
        client.post("/webhooks/google", json={"message": {"data": "e30="}}).status_code
        == 503
    )
    assert (
        client.post("/webhooks/apple", json={"signedPayload": "forged"}).status_code
        == 503
    )


def test_admin_requires_mfa_rejects_replay_and_audits_changes(client, app, member):
    secret = pyotp.random_base32()
    with app.app_context():
        admin = User(
            email="admin@example.com",
            password_hash=password_hash("admin-long-password-123"),
            verified=True,
            is_admin=True,
            totp_secret=Fernet(app.config["DATA_ENCRYPTION_KEY"])
            .encrypt(secret.encode())
            .decode(),
        )
        db.session.add(admin)
        db.session.commit()
    password = "admin-long-password-123"
    assert (
        client.post(
            "/login", data={"email": "admin@example.com", "password": password}
        ).status_code
        == 200
    )
    assert client.get("/admin").status_code == 302
    code = pyotp.TOTP(secret).now()
    assert (
        client.post(
            "/login",
            data={"email": "admin@example.com", "password": password, "code": code},
        ).status_code
        == 302
    )
    response = client.get("/admin")
    assert response.status_code == 200
    assert b"lawyer@example.com" in response.data
    user_id = member[1]
    assert (
        client.post(
            "/admin/users/" + user_id, data={"action": "office", "months": "1"}
        ).status_code
        == 302
    )
    with app.app_context():
        assert (
            db.session.scalar(db.select(db.func.count()).select_from(AuditEvent)) == 1
        )
    assert client.post("/logout").status_code == 302
    assert (
        client.post(
            "/login",
            data={"email": "admin@example.com", "password": password, "code": code},
        ).status_code
        == 200
    )
    assert client.get("/admin").status_code == 302


def test_regular_browser_user_cannot_read_admin(client, member):
    assert (
        client.post(
            "/login",
            data={
                "email": "lawyer@example.com",
                "password": "A-strong-test-password-123",
            },
        ).status_code
        == 302
    )
    assert client.get("/account").status_code == 200
    assert client.get("/admin").status_code == 403
    assert (
        client.post(
            "/admin/users/" + member[1], data={"action": "office", "months": "12"}
        ).status_code
        == 403
    )
