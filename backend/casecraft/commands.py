import time
from pathlib import Path
import click
import pyotp
from cryptography.fernet import Fernet
from .models import (
    db,
    User,
    LoginSession,
    ActionToken,
    ProviderEvent,
    AuditEvent,
    utcnow,
)
from .security import password_hash, valid_email, valid_password


def register_commands(app):
    @app.cli.command("create-admin")
    @click.option("--email", prompt=True)
    @click.option("--password", prompt=True, hide_input=True, confirmation_prompt=True)
    def create_admin(email, password):
        email = email.strip().lower()
        if not valid_email(email) or not valid_password(password):
            raise click.ClickException(
                "Valid email and password of 12–128 characters required."
            )
        if db.session.execute(
            db.select(User).where(User.email == email)
        ).scalar_one_or_none():
            raise click.ClickException(
                "Account exists. No automatic privilege escalation."
            )
        secret = pyotp.random_base32()
        user = User(
            email=email,
            password_hash=password_hash(password),
            verified=True,
            is_admin=True,
            totp_secret=Fernet(app.config["DATA_ENCRYPTION_KEY"])
            .encrypt(secret.encode())
            .decode(),
        )
        db.session.add(user)
        db.session.commit()
        directory = Path(app.instance_path)
        directory.mkdir(parents=True, exist_ok=True)
        path = directory / "admin-mfa-setup.txt"
        path.write_text(
            pyotp.TOTP(secret).provisioning_uri(name=email, issuer_name="CaseCraft")
            + "\nImport into your authenticator. Remove this file after enrollment.\n",
            encoding="utf-8",
        )
        click.echo(f"Administrator created. Private MFA setup file: {path}")

    @app.cli.command("cleanup")
    def cleanup():
        from datetime import timedelta

        db.session.execute(
            db.delete(LoginSession).where(LoginSession.expires_at < utcnow())
        )
        db.session.execute(
            db.delete(ActionToken).where(ActionToken.expires_at < utcnow())
        )
        db.session.execute(
            db.delete(ProviderEvent).where(
                ProviderEvent.processed_at < utcnow() - timedelta(days=180)
            )
        )
        db.session.execute(
            db.delete(AuditEvent).where(
                AuditEvent.created_at < utcnow() - timedelta(days=365)
            )
        )
        db.session.commit()
        mail = Path(app.instance_path) / "mail"
        if mail.exists():
            for file in mail.glob("*.eml"):
                if time.time() - file.stat().st_mtime > 86400:
                    file.unlink()
        click.echo("Expired sessions/tokens and aged diagnostics removed.")
