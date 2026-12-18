import base64
import hashlib
import json
import re
import secrets
import smtplib
from datetime import timedelta
from email.message import EmailMessage
from functools import wraps
from urllib.parse import urlencode
from flask import abort, current_app, g, request, session
from werkzeug.security import generate_password_hash
from .models import db, User, LoginSession, ActionToken, AuditEvent, utcnow


def digest(value):
    return hashlib.sha256(value.encode()).hexdigest()


def password_hash(password):
    return generate_password_hash(password, method="scrypt:32768:8:1")


def valid_password(value):
    return isinstance(value, str) and 12 <= len(value) <= 128


def valid_email(value):
    return (
        isinstance(value, str)
        and len(value) <= 254
        and re.fullmatch(r"[^\s@]+@[^\s@]+\.[^\s@]+", value) is not None
    )


def fields(required=(), optional=()):
    body = request.get_json(silent=True)
    if (
        not isinstance(body, dict)
        or set(body) - set(required) - set(optional)
        or any(k not in body for k in required)
    ):
        abort(400, description="Invalid request fields.")
    if any(not isinstance(v, str) or len(v) > 20000 for v in body.values()):
        abort(400, description="Invalid field value.")
    return body


def current_user(kind="mobile"):
    raw = (
        session.get("credential")
        if kind == "browser"
        else request.headers.get("Authorization", "").removeprefix("Bearer ")
    )
    if not raw or len(raw) > 256:
        return None
    record = db.session.get(LoginSession, digest(raw))
    if not record or record.kind != kind or record.expires_at <= utcnow():
        return None
    user = db.session.get(User, record.user_id)
    if not user or not user.active or not user.verified:
        return None
    g.login_session = record
    return user


def require_user(fn):
    @wraps(fn)
    def wrapped(*args, **kwargs):
        g.user = current_user()
        if not g.user:
            abort(401, description="Sign in required.")
        return fn(*args, **kwargs)

    return wrapped


def issue_session(user, kind="mobile", mfa=False):
    raw = secrets.token_urlsafe(48)
    db.session.add(
        LoginSession(
            id=digest(raw),
            user_id=user.id,
            kind=kind,
            mfa=mfa,
            expires_at=utcnow() + timedelta(hours=8)
            if kind == "browser"
            else utcnow() + timedelta(days=30),
        )
    )
    db.session.commit()
    return raw


def revoke_sessions(user):
    db.session.execute(db.delete(LoginSession).where(LoginSession.user_id == user.id))


def send_action(user, purpose):
    raw = secrets.token_urlsafe(40)
    db.session.execute(
        db.delete(ActionToken).where(
            ActionToken.user_id == user.id, ActionToken.purpose == purpose
        )
    )
    db.session.add(
        ActionToken(
            id=digest(raw),
            user_id=user.id,
            purpose=purpose,
            expires_at=utcnow() + timedelta(minutes=30 if purpose == "reset" else 1440),
        )
    )
    db.session.commit()
    mode = current_app.config["MAIL_MODE"]
    if mode == "memory" and current_app.testing:
        current_app.extensions["outbox"].append({"token": raw, "purpose": purpose})
        return
    url = (
        current_app.config["PUBLIC_URL"]
        + ("/reset-password" if purpose == "reset" else "/verify-email")
        + "?"
        + urlencode({"token": raw})
    )
    msg = EmailMessage()
    msg["To"] = user.email
    msg["From"] = current_app.config["MAIL_FROM"]
    msg["Subject"] = (
        "CaseCraft: reset password" if purpose == "reset" else "CaseCraft: verify email"
    )
    msg.set_content(
        f"Open this link to continue:\n{url}\n\nIgnore this message if you did not request it."
    )
    if mode == "file" and current_app.config["APP_ENV"] == "development":
        from pathlib import Path

        directory = Path(current_app.instance_path) / "mail"
        directory.mkdir(parents=True, exist_ok=True)
        (directory / (secrets.token_hex(12) + ".eml")).write_text(
            msg.as_string(), encoding="utf-8"
        )
        return
    try:
        with smtplib.SMTP(
            current_app.config["SMTP_HOST"], current_app.config["SMTP_PORT"], timeout=10
        ) as smtp:
            smtp.starttls()
            if current_app.config.get("SMTP_USER"):
                smtp.login(
                    current_app.config["SMTP_USER"], current_app.config["SMTP_PASSWORD"]
                )
            smtp.send_message(msg)
    except (OSError, smtplib.SMTPException):
        abort(503, description="Email delivery unavailable. Please try again later.")


def consume_action(raw, purpose):
    token = db.session.execute(
        db.select(ActionToken)
        .where(ActionToken.id == digest(raw), ActionToken.purpose == purpose)
        .with_for_update()
    ).scalar_one_or_none()
    if not token or token.expires_at <= utcnow():
        abort(400, description="Link expired or already used.")
    user = db.session.get(User, token.user_id)
    if not user or not user.active:
        abort(400, description="Link expired or already used.")
    db.session.delete(token)
    return user


def audit(action, actor=None, target=None):
    db.session.add(
        AuditEvent(
            action=action,
            actor_id=actor.id if actor else None,
            target_id=target.id if target else None,
        )
    )


def delete_account(user):
    revoke_sessions(user)
    db.session.execute(db.delete(ActionToken).where(ActionToken.user_id == user.id))
    user.email = f"deleted-{user.id}@removed.invalid"
    user.password_hash = "!deleted"
    user.active = False
    user.verified = False
    user.totp_secret = None
    user.deleted_at = utcnow()
    audit("account.deleted", target=user)
    db.session.commit()


def sign_entitlement(user):
    from .models import Subscription

    now = utcnow()
    subscriptions = (
        db.session.execute(
            db.select(Subscription).where(
                Subscription.user_id == user.id,
                Subscription.state == "active",
                Subscription.expires_at > now,
            )
        )
        .scalars()
        .all()
    )
    expires = max((s.expires_at for s in subscriptions), default=now)
    payload = {
        "sub": user.id,
        "iat": int(now.timestamp()),
        "exp": int(expires.timestamp()),
        "can_edit": bool(subscriptions),
        "product": "casecraft_monthly",
        "aud": "casecraft-mobile",
    }
    # Entitlements expire with paid access. Offline revocation cannot be instantaneous.
    encoded = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode()
    signature = current_app.config["ENTITLEMENT_PRIVATE_KEY"].sign(encoded)
    return {
        "payload": payload,
        "signed": base64.b64encode(encoded).decode(),
        "signature": base64.b64encode(signature).decode(),
    }
