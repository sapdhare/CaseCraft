import time
from datetime import timedelta
from functools import wraps
from cryptography.fernet import Fernet
import pyotp
from flask import (
    Blueprint,
    abort,
    current_app,
    flash,
    g,
    jsonify,
    redirect,
    render_template,
    request,
    session,
    url_for,
)
from sqlalchemy.exc import IntegrityError
from werkzeug.security import check_password_hash
from .models import db, User, Subscription, AuditEvent, utcnow
from .security import (
    current_user,
    issue_session,
    password_hash,
    valid_email,
    valid_password,
    send_action,
    consume_action,
    revoke_sessions,
    delete_account,
    audit,
)

web = Blueprint("web", __name__)


def browser_required(admin=False):
    def decorate(fn):
        @wraps(fn)
        def wrapped(*args, **kwargs):
            g.user = current_user("browser")
            if not g.user:
                return redirect(url_for("web.login"))
            if admin and (not g.user.is_admin or not g.login_session.mfa):
                abort(403)
            return fn(*args, **kwargs)

        return wrapped

    return decorate


@web.get("/")
def home():
    return render_template("home.html")


@web.get("/privacy")
def privacy():
    return render_template("legal.html", kind="privacy")


@web.get("/terms")
def terms():
    return render_template("legal.html", kind="terms")


@web.get("/support")
def support():
    return render_template("support.html")


@web.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        email = request.form.get("email", "").strip().lower()
        password = request.form.get("password", "")
        user = db.session.execute(
            db.select(User).where(User.email == email).with_for_update()
        ).scalar_one_or_none()
        good = (
            user
            and valid_password(password)
            and check_password_hash(user.password_hash, password)
            and user.verified
            and user.active
        )
        mfa = False
        if good and user.is_admin:
            code = request.form.get("code", "")
            secret = (
                Fernet(current_app.config["DATA_ENCRYPTION_KEY"])
                .decrypt(user.totp_secret.encode())
                .decode()
                if user.totp_secret
                else ""
            )
            step = int(time.time()) // 30
            mfa = bool(
                secret
                and code.isdigit()
                and len(code) == 6
                and pyotp.TOTP(secret).verify(code, valid_window=0)
                and step > user.last_totp_step
            )
            good = mfa
            if mfa:
                user.last_totp_step = step
        if good:
            session.clear()
            session.permanent = True
            session["credential"] = issue_session(user, kind="browser", mfa=mfa)
            return redirect(url_for("web.admin" if user.is_admin else "web.account"))
        db.session.rollback()
        flash(
            "Sign-in failed. Check credentials, email verification and administrator code.",
            "error",
        )
    return render_template("auth.html", mode="login")


@web.route("/register", methods=["GET", "POST"])
def register():
    if request.method == "POST":
        email = request.form.get("email", "").strip().lower()
        password = request.form.get("password", "")
        if not valid_email(email) or not valid_password(password):
            flash("Use a valid email and a password of 12–128 characters.", "error")
        else:
            user = db.session.execute(
                db.select(User).where(User.email == email)
            ).scalar_one_or_none()
            if user is None:
                user = User(email=email, password_hash=password_hash(password))
                db.session.add(user)
                try:
                    db.session.commit()
                except IntegrityError:
                    db.session.rollback()
                    user = None
            if user and user.active and not user.verified:
                send_action(user, "verify")
            flash(
                "Check your email to continue. Existing accounts can sign in.",
                "success",
            )
            return redirect(url_for("web.login"))
    return render_template("auth.html", mode="register")


@web.route("/forgot-password", methods=["GET", "POST"])
def forgot():
    if request.method == "POST":
        user = db.session.execute(
            db.select(User).where(
                User.email == request.form.get("email", "").strip().lower(),
                User.active.is_(True),
            )
        ).scalar_one_or_none()
        if user:
            send_action(user, "reset")
        flash("If the account exists, recovery instructions have been sent.", "success")
    return render_template("auth.html", mode="forgot")


@web.route("/verify-email", methods=["GET", "POST"])
def verify():
    if request.method == "POST":
        user = consume_action(request.form.get("token", ""), "verify")
        user.verified = True
        db.session.commit()
        flash("Email verified. Sign in to continue.", "success")
        return redirect(url_for("web.login"))
    return render_template(
        "auth.html", mode="verify", token=request.args.get("token", "")
    )


@web.route("/reset-password", methods=["GET", "POST"])
def reset():
    if request.method == "POST":
        password = request.form.get("password", "")
        if not valid_password(password):
            abort(400, description="Use 12–128 characters.")
        user = consume_action(request.form.get("token", ""), "reset")
        user.password_hash = password_hash(password)
        revoke_sessions(user)
        db.session.commit()
        flash("Password reset. Sign in again.", "success")
        return redirect(url_for("web.login"))
    return render_template(
        "auth.html", mode="reset", token=request.args.get("token", "")
    )


@web.post("/logout")
@browser_required()
def logout():
    db.session.delete(g.login_session)
    db.session.commit()
    session.clear()
    return redirect(url_for("web.home"))


@web.get("/account")
@browser_required()
def account():
    subscriptions = (
        db.session.execute(
            db.select(Subscription)
            .where(Subscription.user_id == g.user.id)
            .order_by(Subscription.expires_at.desc())
        )
        .scalars()
        .all()
    )
    return render_template("account.html", subscriptions=subscriptions, now=utcnow())


@web.get("/account/export")
@browser_required()
def export():
    subscriptions = (
        db.session.execute(
            db.select(Subscription).where(Subscription.user_id == g.user.id)
        )
        .scalars()
        .all()
    )
    response = jsonify(
        user=g.user.public(),
        subscriptions=[
            {
                "provider": s.provider,
                "state": s.state,
                "expires_at": s.expires_at.isoformat(),
            }
            for s in subscriptions
        ],
    )
    response.headers["Content-Disposition"] = (
        "attachment; filename=casecraft-account.json"
    )
    return response


@web.post("/account/delete")
@browser_required()
def delete():
    if g.user.is_admin:
        abort(400, description="Administrator deletion requires another administrator.")
    if not check_password_hash(g.user.password_hash, request.form.get("password", "")):
        abort(401, description="Password incorrect.")
    delete_account(g.user)
    session.clear()
    flash("Service account deleted. Cancel store billing separately.", "success")
    return redirect(url_for("web.home"))


@web.get("/admin")
@browser_required(admin=True)
def admin():
    page = max(1, min(request.args.get("page", 1, type=int), 100000))
    query = db.select(User)
    search = request.args.get("q", "").strip()[:254]
    if search:
        query = query.where(User.email.ilike("%" + search + "%"))
    users = db.paginate(
        query.order_by(User.created_at.desc()), page=page, per_page=25, error_out=False
    )
    ids = [u.id for u in users.items]
    subscriptions = (
        db.session.execute(
            db.select(Subscription)
            .where(Subscription.user_id.in_(ids))
            .order_by(Subscription.expires_at.desc())
        )
        .scalars()
        .all()
        if ids
        else []
    )
    latest = {}
    for item in subscriptions:
        latest.setdefault(item.user_id, item)
    events = (
        db.session.execute(
            db.select(AuditEvent).order_by(AuditEvent.created_at.desc()).limit(30)
        )
        .scalars()
        .all()
    )
    return render_template(
        "admin.html",
        users=users,
        latest=latest,
        events=events,
        q=search,
        count=db.session.scalar(db.select(db.func.count()).select_from(User)),
        paid=db.session.scalar(
            db.select(db.func.count(db.distinct(Subscription.user_id))).where(
                Subscription.state == "active", Subscription.expires_at > utcnow()
            )
        ),
    )


@web.post("/admin/users/<user_id>")
@browser_required(admin=True)
def admin_user(user_id):
    target = db.session.get(User, user_id)
    if not target or target.is_admin or target.deleted_at:
        abort(400, description="This account cannot be changed here.")
    action = request.form.get("action")
    if action == "suspend":
        target.active = False
        revoke_sessions(target)
    elif action == "activate":
        target.active = True
    elif action == "office":
        months = request.form.get("months", 1, type=int)
        if months < 1 or months > 12:
            abort(400)
        record = db.session.execute(
            db.select(Subscription).where(
                Subscription.provider == "office", Subscription.external_id == target.id
            )
        ).scalar_one_or_none()
        if record is None:
            record = Subscription(
                user_id=target.id,
                provider="office",
                external_id=target.id,
                product_id="casecraft_monthly",
            )
            db.session.add(record)
        record.state = "active"
        record.expires_at = utcnow() + timedelta(days=30 * months)
    else:
        abort(400)
    audit("admin." + action, actor=g.user, target=target)
    db.session.commit()
    flash("Account updated. Phones receive changes when they reconnect.", "success")
    return redirect(url_for("web.admin"))
