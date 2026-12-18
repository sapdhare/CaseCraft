from flask import Blueprint, abort, g, jsonify
from sqlalchemy.exc import IntegrityError
from werkzeug.security import check_password_hash
from .models import db, User, Subscription
from .security import (
    fields,
    valid_email,
    valid_password,
    password_hash,
    issue_session,
    require_user,
    send_action,
    consume_action,
    revoke_sessions,
    sign_entitlement,
    delete_account,
)

api = Blueprint("api", __name__, url_prefix="/api/v1")


@api.post("/auth/register")
def register():
    data = fields(("email", "password"))
    email = data["email"].strip().lower()
    if not valid_email(email) or not valid_password(data["password"]):
        abort(400, description="Use a valid email and a password of 12–128 characters.")
    user = db.session.execute(
        db.select(User).where(User.email == email)
    ).scalar_one_or_none()
    if user is None:
        user = User(email=email, password_hash=password_hash(data["password"]))
        db.session.add(user)
        try:
            db.session.commit()
        except IntegrityError:
            db.session.rollback()
            return jsonify(message="Check your email to continue."), 202
        send_action(user, "verify")
    elif not user.verified and user.active:
        send_action(user, "verify")
    return jsonify(message="Check your email to continue."), 202


@api.post("/auth/login")
def login():
    data = fields(("email", "password"))
    if not valid_email(data["email"]) or not valid_password(data["password"]):
        abort(401, description="Invalid credentials or email not verified.")
    user = db.session.execute(
        db.select(User).where(User.email == data["email"].strip().lower())
    ).scalar_one_or_none()
    if (
        not user
        or not check_password_hash(user.password_hash, data["password"])
        or not user.verified
        or not user.active
    ):
        abort(401, description="Invalid credentials or email not verified.")
    if user.is_admin:
        abort(403, description="Use the protected administrator website.")
    return jsonify(
        token=issue_session(user),
        user=user.public(),
        entitlement=sign_entitlement(user),
    )


@api.post("/auth/verify-email")
def verify_email():
    data = fields(("token",))
    user = consume_action(data["token"], "verify")
    user.verified = True
    db.session.commit()
    return jsonify(message="Email verified. You can sign in.")


@api.post("/auth/forgot-password")
def forgot_password():
    data = fields(("email",))
    user = db.session.execute(
        db.select(User).where(
            User.email == data["email"].strip().lower(), User.active.is_(True)
        )
    ).scalar_one_or_none()
    if user:
        send_action(user, "reset")
    return jsonify(
        message="If the account exists, recovery instructions have been sent."
    ), 202


@api.post("/auth/reset-password")
def reset_password():
    data = fields(("token", "password"))
    if not valid_password(data["password"]):
        abort(400, description="Use 12–128 characters.")
    user = consume_action(data["token"], "reset")
    user.password_hash = password_hash(data["password"])
    revoke_sessions(user)
    db.session.commit()
    return jsonify(message="Password reset. Sign in again.")


@api.post("/auth/logout")
@require_user
def logout():
    db.session.delete(g.login_session)
    db.session.commit()
    return jsonify(message="Signed out.")


@api.get("/me")
@require_user
def me():
    return jsonify(g.user.public())


@api.get("/entitlement")
@require_user
def entitlement():
    return jsonify(sign_entitlement(g.user))


@api.get("/account/export")
@require_user
def export_account():
    subs = (
        db.session.execute(
            db.select(Subscription).where(Subscription.user_id == g.user.id)
        )
        .scalars()
        .all()
    )
    return jsonify(
        user=g.user.public(),
        subscriptions=[
            {
                "provider": s.provider,
                "state": s.state,
                "expires_at": s.expires_at.isoformat(),
                "product": s.product_id,
            }
            for s in subs
        ],
    )


@api.post("/account/delete")
@require_user
def remove_account():
    data = fields(("password",))
    if not check_password_hash(g.user.password_hash, data["password"]):
        abort(401, description="Password incorrect.")
    delete_account(g.user)
    return jsonify(
        message="Service account deleted. Cancel store subscriptions separately. Local records are not uploaded or erased."
    )
