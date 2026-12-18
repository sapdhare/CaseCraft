"""Create local-only demo access; never an application authentication bypass."""

import json
import secrets
import sys
from datetime import timedelta
from pathlib import Path
import pyotp
from cryptography.fernet import Fernet

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from casecraft import create_app
from casecraft.models import db, User, Subscription, utcnow
from casecraft.security import password_hash

app = create_app()
with app.app_context():
    if app.config["APP_ENV"] != "development":
        raise SystemExit("Demo setup is permitted only in development.")
    path = Path(app.instance_path) / "demo-access.json"
    if path.exists():
        raise SystemExit("Demo access already exists; credentials were not changed.")
    secret = pyotp.random_base32()
    credentials = {}
    for label, email in [
        ("admin", "admin@casecraft.local"),
        ("office", "office@casecraft.local"),
    ]:
        if db.session.execute(
            db.select(User).where(User.email == email)
        ).scalar_one_or_none():
            raise SystemExit("Demo identity already exists. Refusing to overwrite.")
        password = secrets.token_urlsafe(24)
        user = User(
            email=email,
            password_hash=password_hash(password),
            verified=True,
            is_admin=label == "admin",
            totp_secret=Fernet(app.config["DATA_ENCRYPTION_KEY"])
            .encrypt(secret.encode())
            .decode()
            if label == "admin"
            else None,
        )
        db.session.add(user)
        db.session.flush()
        if label == "office":
            db.session.add(
                Subscription(
                    user_id=user.id,
                    provider="office",
                    external_id=user.id,
                    product_id="casecraft_monthly",
                    state="active",
                    expires_at=utcnow() + timedelta(days=30),
                )
            )
        credentials[label] = {"email": email, "password": password, "id": user.id}
    credentials["admin"]["totp_secret"] = secret
    credentials["admin"]["totp_uri"] = pyotp.TOTP(secret).provisioning_uri(
        name=credentials["admin"]["email"], issuer_name="CaseCraft Local Demo"
    )
    db.session.commit()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(credentials, indent=2), encoding="utf-8")
    print(
        "Local demo accounts created. Private credentials saved in backend/instance/demo-access.json."
    )
