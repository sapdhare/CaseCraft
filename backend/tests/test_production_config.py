import pytest
from casecraft import create_app


def test_production_rejects_placeholder_domain_and_sandbox(app):
    config = dict(app.config)
    config.update(
        APP_ENV="production",
        PUBLIC_URL="https://YOUR_DOMAIN",
        MAIL_MODE="smtp",
        SMTP_HOST="smtp.example.com",
        MAIL_FROM="sender@example.com",
        SUPPORT_EMAIL="support@example.com",
        PUBLISHER_NAME="Test Publisher",
        RATELIMIT_STORAGE_URI="redis://127.0.0.1:6379/0",
    )
    with pytest.raises(RuntimeError):
        create_app(config)
    config.update(PUBLIC_URL="https://casecraft.example", APPLE_ENVIRONMENT="Sandbox")
    with pytest.raises(RuntimeError):
        create_app(config)
