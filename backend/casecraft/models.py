import uuid
from datetime import datetime, timezone
from flask_sqlalchemy import SQLAlchemy
from sqlalchemy import CheckConstraint, UniqueConstraint

db = SQLAlchemy()


def utcnow():
    return datetime.now(timezone.utc)


def new_id():
    return str(uuid.uuid4())


class User(db.Model):
    __tablename__ = "users"
    id = db.Column(db.String(36), primary_key=True, default=new_id)
    email = db.Column(db.String(254), unique=True, nullable=False)
    password_hash = db.Column(db.String(512), nullable=False)
    verified = db.Column(db.Boolean, nullable=False, default=False)
    active = db.Column(db.Boolean, nullable=False, default=True)
    is_admin = db.Column(db.Boolean, nullable=False, default=False)
    totp_secret = db.Column(db.Text)
    last_totp_step = db.Column(db.BigInteger, nullable=False, default=-1)
    created_at = db.Column(db.DateTime(timezone=True), nullable=False, default=utcnow)
    deleted_at = db.Column(db.DateTime(timezone=True))

    def public(self):
        return {
            "id": self.id,
            "email": self.email,
            "verified": self.verified,
            "created_at": self.created_at.isoformat(),
        }


class LoginSession(db.Model):
    __tablename__ = "login_sessions"
    id = db.Column(db.String(64), primary_key=True)
    user_id = db.Column(
        db.String(36),
        db.ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    kind = db.Column(db.String(8), nullable=False)
    expires_at = db.Column(db.DateTime(timezone=True), nullable=False, index=True)
    mfa = db.Column(db.Boolean, nullable=False, default=False)
    __table_args__ = (
        CheckConstraint("kind IN ('mobile','browser')", name="session_kind"),
    )


class ActionToken(db.Model):
    __tablename__ = "action_tokens"
    id = db.Column(db.String(64), primary_key=True)
    user_id = db.Column(
        db.String(36),
        db.ForeignKey("users.id", ondelete="CASCADE"),
        nullable=False,
        index=True,
    )
    purpose = db.Column(db.String(12), nullable=False)
    expires_at = db.Column(db.DateTime(timezone=True), nullable=False, index=True)
    __table_args__ = (
        CheckConstraint("purpose IN ('verify','reset')", name="token_purpose"),
    )


class Subscription(db.Model):
    __tablename__ = "subscriptions"
    id = db.Column(db.String(36), primary_key=True, default=new_id)
    user_id = db.Column(
        db.String(36),
        db.ForeignKey("users.id", ondelete="RESTRICT"),
        nullable=False,
        index=True,
    )
    provider = db.Column(db.String(12), nullable=False)
    external_id = db.Column(db.Text, nullable=False)
    purchase_reference = db.Column(db.Text)
    product_id = db.Column(db.String(120), nullable=False)
    state = db.Column(db.String(16), nullable=False)
    expires_at = db.Column(db.DateTime(timezone=True), nullable=False)
    updated_at = db.Column(
        db.DateTime(timezone=True), nullable=False, default=utcnow, onupdate=utcnow
    )
    __table_args__ = (
        UniqueConstraint("provider", "external_id", name="purchase_owner"),
        CheckConstraint(
            "provider IN ('apple','google','office')", name="subscription_provider"
        ),
        CheckConstraint(
            "state IN ('active','expired','revoked','pending')",
            name="subscription_state",
        ),
    )


class ProviderEvent(db.Model):
    __tablename__ = "provider_events"
    id = db.Column(db.String(200), primary_key=True)
    provider = db.Column(db.String(12), nullable=False)
    processed_at = db.Column(
        db.DateTime(timezone=True), nullable=False, default=utcnow, index=True
    )


class AuditEvent(db.Model):
    __tablename__ = "audit_events"
    id = db.Column(db.String(36), primary_key=True, default=new_id)
    actor_id = db.Column(db.String(36), db.ForeignKey("users.id", ondelete="SET NULL"))
    target_id = db.Column(db.String(36), db.ForeignKey("users.id", ondelete="SET NULL"))
    action = db.Column(db.String(80), nullable=False)
    created_at = db.Column(
        db.DateTime(timezone=True), nullable=False, default=utcnow, index=True
    )
