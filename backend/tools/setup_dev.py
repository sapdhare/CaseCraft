"""Create private local environment. Never creates production credentials."""

import base64
import json
import secrets
from pathlib import Path
from cryptography.fernet import Fernet
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

root = Path(__file__).resolve().parents[1]
instance = root / "instance"
instance.mkdir(exist_ok=True)
key_path = instance / "entitlement.pem"
if not key_path.exists():
    key = Ed25519PrivateKey.generate()
    key_path.write_bytes(
        key.private_bytes(
            serialization.Encoding.PEM,
            serialization.PrivateFormat.PKCS8,
            serialization.NoEncryption(),
        )
    )
key = serialization.load_pem_private_key(key_path.read_bytes(), password=None)
public = base64.b64encode(
    key.public_key().public_bytes(
        serialization.Encoding.Raw, serialization.PublicFormat.Raw
    )
).decode()
env = root / ".env"
if not env.exists():
    env.write_text(
        "\n".join(
            [
                "APP_ENV=development",
                "PUBLIC_URL=http://127.0.0.1:5000",
                "DATABASE_URL=postgresql+psycopg://casecraft@127.0.0.1:55439/casecraft",
                "SECRET_KEY=" + secrets.token_urlsafe(48),
                "DATA_ENCRYPTION_KEY=" + Fernet.generate_key().decode(),
                "ENTITLEMENT_KEY_FILE=" + key_path.as_posix(),
                "RATELIMIT_STORAGE_URI=memory://",
                "MAIL_MODE=file",
                "MAIL_FROM=casecraft@localhost",
                "SUPPORT_EMAIL=",
                "PUBLISHER_NAME=",
                "",
            ]
        ),
        encoding="utf-8",
    )
config = root.parent / "config"
config.mkdir(exist_ok=True)
(config / "dev.json").write_text(
    json.dumps(
        {
            "API_BASE_URL": "http://10.0.2.2:5000",
            "ALLOW_LOCAL_HTTP": "true",
            "ENTITLEMENT_PUBLIC_KEY": public,
            "SUBSCRIPTION_PRODUCT_ID": "casecraft_monthly",
        },
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)
ios_config = {
    "API_BASE_URL": "http://localhost:5000",
    "ALLOW_LOCAL_HTTP": "true",
    "ENTITLEMENT_PUBLIC_KEY": public,
    "SUBSCRIPTION_PRODUCT_ID": "casecraft_monthly",
}
(config / "ios-dev.json").write_text(
    json.dumps(ios_config, indent=2) + "\n", encoding="utf-8"
)

print(
    "Private development environment generated. Android emulator config: config/dev.json"
)
print("Production domain, email, signing and store credentials remain unconfigured.")
