from datetime import timedelta
import json
from casecraft.models import db, Subscription, utcnow


def test_accounts_verify_before_login_and_never_accept_practice_data(client, app):
    assert client.get("/api/v1/me").status_code == 401
    assert (
        client.post(
            "/api/v1/auth/register",
            json={
                "email": "a@example.com",
                "password": "long-test-password",
                "cases": [],
            },
        ).status_code
        == 400
    )
    assert (
        client.post(
            "/api/v1/auth/register",
            json={"email": "a@example.com", "password": "long-test-password"},
        ).status_code
        == 202
    )
    assert (
        client.post(
            "/api/v1/auth/login",
            json={"email": "a@example.com", "password": "long-test-password"},
        ).status_code
        == 401
    )
    token = app.extensions["outbox"][-1]["token"]
    assert (
        client.post("/api/v1/auth/verify-email", json={"token": token}).status_code
        == 200
    )
    assert (
        client.post("/api/v1/auth/verify-email", json={"token": token}).status_code
        == 400
    )


def test_revocation_reset_and_account_export(client, app, member):
    headers, user_id = member
    assert client.get("/api/v1/me", headers=headers).get_json()["id"] == user_id
    exported = client.get("/api/v1/account/export", headers=headers).get_json()
    assert "password_hash" not in json.dumps(exported)
    assert (
        client.post(
            "/api/v1/auth/forgot-password", json={"email": "lawyer@example.com"}
        ).status_code
        == 202
    )
    token = app.extensions["outbox"][-1]["token"]
    assert (
        client.post(
            "/api/v1/auth/reset-password",
            json={"token": token, "password": "new-long-test-password"},
        ).status_code
        == 200
    )
    assert client.get("/api/v1/me", headers=headers).status_code == 401


def test_entitlement_is_signed_and_expires(client, app, member):
    headers, user_id = member
    data = client.get("/api/v1/entitlement", headers=headers).get_json()
    assert data["payload"]["can_edit"] is False
    assert data["signature"]
    with app.app_context():
        db.session.add(
            Subscription(
                user_id=user_id,
                provider="office",
                external_id="office-1",
                product_id="casecraft_monthly",
                state="active",
                expires_at=utcnow() + timedelta(days=30),
            )
        )
        db.session.commit()
    data = client.get("/api/v1/entitlement", headers=headers).get_json()
    assert data["payload"]["can_edit"] is True
    assert data["payload"]["sub"] == user_id
    assert data["payload"]["exp"] > data["payload"]["iat"]


def test_fake_purchase_never_unlocks(client, member):
    headers, _ = member
    result = client.post(
        "/api/v1/purchases/verify",
        headers=headers,
        json={
            "provider": "google",
            "purchase_token": "made-up",
            "product_id": "casecraft_monthly",
        },
    )
    assert result.status_code in (400, 503)
    assert (
        client.get("/api/v1/entitlement", headers=headers).get_json()["payload"][
            "can_edit"
        ]
        is False
    )
    assert (
        client.post(
            "/api/v1/purchases/verify",
            headers=headers,
            json={"provider": "office", "expires_at": "2099-01-01"},
        ).status_code
        == 400
    )


def test_website_admin_boundaries_and_headers(client, member):
    assert client.get("/").status_code == 200
    assert b"799" in client.get("/").data
    assert client.get("/admin").status_code == 302
    assert client.get("/admin", headers=member[0]).status_code == 302
    response = client.get("/privacy")
    assert response.status_code == 200
    assert "frame-ancestors 'none'" in response.headers["Content-Security-Policy"]
    assert response.headers["X-Content-Type-Options"] == "nosniff"


def test_browser_csrf_enforced(app, client):
    app.config["WTF_CSRF_ENABLED"] = True
    assert (
        client.post(
            "/login", data={"email": "x@example.com", "password": "long-test-password"}
        ).status_code
        == 400
    )


def test_delete_revokes_account_without_server_practice_data(client, member):
    headers, _ = member
    assert (
        client.post(
            "/api/v1/account/delete", headers=headers, json={"password": "wrong"}
        ).status_code
        == 401
    )
    assert (
        client.post(
            "/api/v1/account/delete",
            headers=headers,
            json={"password": "A-strong-test-password-123"},
        ).status_code
        == 200
    )
    assert client.get("/api/v1/me", headers=headers).status_code == 401
