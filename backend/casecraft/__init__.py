import os
from datetime import timedelta
from pathlib import Path
from cryptography.fernet import Fernet
from cryptography.hazmat.primitives import serialization
from dotenv import load_dotenv
from flask import Flask, jsonify, request
from flask_migrate import Migrate
from flask_wtf.csrf import CSRFProtect
from flask_limiter import Limiter
from flask_limiter.util import get_remote_address
from werkzeug.exceptions import HTTPException
from .models import db

csrf = CSRFProtect()


def create_app(overrides=None):
    load_dotenv(Path(__file__).resolve().parents[1] / ".env")
    app = Flask(__name__, instance_relative_config=True)
    app.config.update(
        APP_ENV=os.getenv("APP_ENV", "development"),
        SECRET_KEY=os.getenv("SECRET_KEY"),
        SQLALCHEMY_DATABASE_URI=os.getenv(
            "DATABASE_URL", "postgresql+psycopg://casecraft@127.0.0.1:55439/casecraft"
        ),
        SQLALCHEMY_TRACK_MODIFICATIONS=False,
        SQLALCHEMY_ENGINE_OPTIONS={"pool_pre_ping": True},
        MAX_CONTENT_LENGTH=65536,
        SESSION_COOKIE_HTTPONLY=True,
        SESSION_COOKIE_SAMESITE="Lax",
        PERMANENT_SESSION_LIFETIME=timedelta(hours=8),
        WTF_CSRF_TIME_LIMIT=timedelta(hours=2),
        PUBLIC_URL=os.getenv("PUBLIC_URL", "http://127.0.0.1:5000").rstrip("/"),
        SUPPORT_EMAIL=os.getenv("SUPPORT_EMAIL", ""),
        PUBLISHER_NAME=os.getenv("PUBLISHER_NAME", ""),
        MAIL_MODE=os.getenv("MAIL_MODE", "file"),
        MAIL_FROM=os.getenv("MAIL_FROM", "casecraft@localhost"),
        SMTP_HOST=os.getenv("SMTP_HOST", ""),
        SMTP_PORT=int(os.getenv("SMTP_PORT", "587")),
        SMTP_USER=os.getenv("SMTP_USER", ""),
        SMTP_PASSWORD=os.getenv("SMTP_PASSWORD", ""),
        DATA_ENCRYPTION_KEY=os.getenv("DATA_ENCRYPTION_KEY"),
        RATELIMIT_STORAGE_URI=os.getenv("RATELIMIT_STORAGE_URI", "memory://"),
        GOOGLE_PACKAGE_NAME=os.getenv("GOOGLE_PACKAGE_NAME", ""),
        GOOGLE_CREDENTIALS_FILE=os.getenv("GOOGLE_CREDENTIALS_FILE", ""),
        GOOGLE_PRODUCT_ID=os.getenv("GOOGLE_PRODUCT_ID", "casecraft_monthly"),
        GOOGLE_PUSH_AUDIENCE=os.getenv("GOOGLE_PUSH_AUDIENCE", ""),
        GOOGLE_PUSH_EMAIL=os.getenv("GOOGLE_PUSH_EMAIL", ""),
        APPLE_BUNDLE_ID=os.getenv("APPLE_BUNDLE_ID", ""),
        APPLE_APP_ID=os.getenv("APPLE_APP_ID", ""),
        APPLE_ISSUER_ID=os.getenv("APPLE_ISSUER_ID", ""),
        APPLE_KEY_ID=os.getenv("APPLE_KEY_ID", ""),
        APPLE_KEY_FILE=os.getenv("APPLE_KEY_FILE", ""),
        APPLE_ROOT_CERTS=os.getenv("APPLE_ROOT_CERTS", ""),
        APPLE_ENVIRONMENT=os.getenv("APPLE_ENVIRONMENT", "Production"),
        APPLE_PRODUCT_ID=os.getenv("APPLE_PRODUCT_ID", "casecraft_monthly"),
    )
    if overrides:
        app.config.update(overrides)
    production = app.config["APP_ENV"] == "production"
    app.config["SESSION_COOKIE_SECURE"] = production
    if not app.config["SECRET_KEY"] or len(app.config["SECRET_KEY"]) < 32:
        raise RuntimeError("Generate a SECRET_KEY with at least 32 characters.")
    if production and (
        not app.config["PUBLIC_URL"].startswith("https://")
        or app.config["MAIL_MODE"] != "smtp"
        or app.config["RATELIMIT_STORAGE_URI"] == "memory://"
    ):
        raise RuntimeError(
            "Production requires HTTPS PUBLIC_URL, SMTP and shared rate-limit storage."
        )
    if production:
        from urllib.parse import urlsplit

        host = urlsplit(app.config["PUBLIC_URL"]).hostname
        if (
            not host
            or "your_domain" in host.lower()
            or app.config["SECRET_KEY"].startswith("GENERATE")
        ):
            raise RuntimeError(
                "Real publisher domain and generated secrets are required."
            )
        if app.config["APPLE_ENVIRONMENT"] != "Production":
            raise RuntimeError("Sandbox billing is not permitted in production.")
        if not all(
            app.config[k]
            for k in ["PUBLISHER_NAME", "SUPPORT_EMAIL", "SMTP_HOST", "MAIL_FROM"]
        ):
            raise RuntimeError(
                "Publisher identity, support contact and SMTP are required."
            )
        app.config["TRUSTED_HOSTS"] = [host]
    if not app.config.get("ENTITLEMENT_PRIVATE_KEY"):
        key_file = os.getenv(
            "ENTITLEMENT_KEY_FILE", str(Path(app.instance_path) / "entitlement.pem")
        )
        app.config["ENTITLEMENT_PRIVATE_KEY"] = serialization.load_pem_private_key(
            Path(key_file).read_bytes(), password=None
        )
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

    if not isinstance(app.config["ENTITLEMENT_PRIVATE_KEY"], Ed25519PrivateKey):
        raise RuntimeError("An Ed25519 entitlement signing key is required.")
    if not app.config.get("DATA_ENCRYPTION_KEY"):
        if not app.testing:
            raise RuntimeError("DATA_ENCRYPTION_KEY required.")
        app.config["DATA_ENCRYPTION_KEY"] = Fernet.generate_key().decode()
    Fernet(app.config["DATA_ENCRYPTION_KEY"])
    if not app.config["SQLALCHEMY_DATABASE_URI"].startswith("postgresql"):
        raise RuntimeError("PostgreSQL is required.")
    db.init_app(app)
    Migrate(app, db)
    csrf.init_app(app)
    limiter = Limiter(
        get_remote_address,
        app=app,
        default_limits=["240 per minute"],
        storage_uri=app.config["RATELIMIT_STORAGE_URI"],
    )
    from .api import api
    from .billing import billing
    from .web import web

    csrf.exempt(api)
    csrf.exempt(billing)
    limiter.limit("10 per minute; 100 per hour")(api)
    limiter.limit("10 per minute", methods=["POST"])(web)
    app.register_blueprint(api)
    app.register_blueprint(billing)
    app.register_blueprint(web)
    app.extensions["outbox"] = []

    @app.after_request
    def headers(response):
        response.headers["Content-Security-Policy"] = (
            "default-src 'self'; style-src 'self'; img-src 'self' data:; script-src 'none'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'"
        )
        response.headers["X-Content-Type-Options"] = "nosniff"
        response.headers["Referrer-Policy"] = "no-referrer"
        response.headers["Permissions-Policy"] = (
            "camera=(), microphone=(), geolocation=()"
        )
        if production:
            response.headers["Strict-Transport-Security"] = (
                "max-age=31536000; includeSubDomains"
            )
        if request.path.startswith(
            ("/api/", "/admin", "/account", "/login", "/reset", "/verify")
        ):
            response.headers["Cache-Control"] = "no-store"
        return response

    @app.errorhandler(HTTPException)
    def http_error(error):
        db.session.rollback()
        return jsonify(error=error.description), error.code

    @app.errorhandler(Exception)
    def unexpected(error):
        db.session.rollback()
        if app.testing:
            raise error
        app.logger.error("Request failed: %s", type(error).__name__)
        return jsonify(error="Service temporarily unavailable."), 500

    @app.get("/health")
    def health():
        db.session.execute(db.text("SELECT 1"))
        return jsonify(status="ok")

    from .commands import register_commands

    register_commands(app)
    return app
