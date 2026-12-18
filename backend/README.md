# CaseCraft service

Flask API, website and MFA-protected admin. PostgreSQL stores accounts and billing only. There are no endpoints or tables for client/practice records.

## Local startup

From the repository root, create a Python 3.13 virtual environment and install `backend/requirements-dev.txt`. Run `python backend/tools/setup_dev.py` once. It creates an ignored `backend/.env`, development signing key and Android emulator configuration. Existing environment files are preserved. Development mail is written to ignored `backend/instance/mail/`; it is never sent externally.

The generated environment expects PostgreSQL on `127.0.0.1:55439`, database/user `casecraft`. The implementation session has initialized this locally. On another machine, configure an existing PostgreSQL installation or use Compose with a private `POSTGRES_PASSWORD`, then set `DATABASE_URL` to that service. Production must use authenticated PostgreSQL connections and network isolation; local trust authentication is for development only.

From `backend/`:

```powershell
python -m flask --app casecraft:create_app db upgrade
python -m flask --app casecraft:create_app db check
waitress-serve --listen=127.0.0.1:5000 wsgi:app
```

Open `http://127.0.0.1:5000`. Create an account, then open its verification message in `instance/mail/`. To create the first administrator:

```powershell
python -m flask --app casecraft:create_app create-admin
```

Password entry is hidden. Import `instance/admin-mfa-setup.txt` into an authenticator and remove that file afterward. Administrator access cannot be granted through a public API. `python tools/setup_demo.py` creates development-only demonstration accounts and private local access notes; it refuses production.

## API

Base path: `/api/v1`. JSON only. Unknown fields are rejected. Authentication uses `Authorization: Bearer <opaque token>`. Tokens are stored hashed server-side, expire in 30 days, and are revoked on reset/deletion/logout. Browser sessions are separate, expire in 8 hours and require CSRF tokens for forms. No CORS wildcard is enabled.

| Method/path | Input | Result |
|---|---|---|
| POST `/auth/register` | email, password (12–128 characters) | 202 generic verification notice |
| POST `/auth/verify-email` | token | Consume one-time verification token |
| POST `/auth/login` | email, password | token, user, signed entitlement |
| POST `/auth/forgot-password` | email | 202 generic recovery notice |
| POST `/auth/reset-password` | token, password | Reset password; revoke sessions |
| POST `/auth/logout` | authenticated | Revoke this token |
| GET `/me` | authenticated | Account identity |
| GET `/entitlement` | authenticated | Signed subscription status |
| POST `/purchases/verify` | provider (`apple`/`google`), purchase_token, product_id | Verify with store; return signed entitlement |
| GET `/account/export` | authenticated | Service identity and billing metadata |
| POST `/account/delete` | password; authenticated | Delete service identity; keep pseudonymous purchase ownership |

Errors use `{"error":"message"}` with HTTP 400/401/403/409/413/429/503 as appropriate. `/health` checks database connectivity. Store webhooks are `/webhooks/apple` (verified signed notification) and `/webhooks/google` (verified Pub/Sub OIDC plus authoritative purchase lookup). Forged client expiry dates never grant access.

Apple `purchase_token` is the transaction ID, not a receipt blob. Google uses the purchase token. The mobile account UUID is supplied to the store as its account identifier; store ownership must match the signed-in service account. Purchase references are encrypted server-side. The monthly product defaults to `casecraft_monthly`; configure its price as INR 799 in each store.

## Entitlement format

`signed` contains base64 UTF-8 JSON. `signature` contains its base64 Ed25519 signature. Verify the bytes in `signed` with the public key compiled into the app. Use the verified content, not unsigned response fields. Claims: `sub`, `aud=casecraft-mobile`, `iat`, `exp`, `can_edit`, `product`. Offline editing lasts through verified subscription expiry. Renewal requires reconnection; revocation while offline cannot be immediate. Expiry never deletes local records.

## Database

`schema.sql` is a PostgreSQL schema export. Use Alembic migrations for application deployments (`flask db upgrade`), not both import methods. Tables: users, login_sessions, action_tokens, subscriptions, provider_events, audit_events. Uniqueness prevents a purchase belonging to two accounts. All times are UTC.

## Production configuration

Use `.env.example`, a private Ed25519 key, a private Fernet key, a random Flask secret, HTTPS termination, SMTP, a shared Redis limiter, publisher identities and store credentials. Keep key files outside the image. Compose binds the web port to loopback; configure your reverse proxy and authentication at the database. Do not expose database/Redis ports. Configure Compose `DATABASE_URL` to `db:5432`, Redis to `redis:6379`, and mount key paths consistently. Run migrations as a controlled deployment step, not in each worker startup.

Install Apple root certificates from Apple PKI. Configure production bundle/app IDs and App Store server API credentials. Configure Google Android Publisher credentials, Pub/Sub push audience/service-account email and package ID. Do not enable sandbox verification in a production deployment. Store purchase/restore and renewal/refund sandbox tests remain required when developer accounts are available.

Run `flask --app casecraft:create_app cleanup` daily. Expired sessions/tokens are deleted; provider events retain 180 days and administrative audit retains 365 days. Deployment backups must expire within 30 days. Service-account deletion removes email/password/MFA/session data. Pseudonymous subscription references remain for ownership and dispute handling; define the final billing retention policy with the publisher before public launch. CaseCraft never holds the practice-data backups.

## Tests

Use a **dedicated disposable PostgreSQL database**. Tests recreate mapped tables.

```powershell
$env:TEST_DATABASE_URL='postgresql+psycopg://USER:PASSWORD@127.0.0.1:5432/casecraft_test'
python -m pytest tests -q
pip-audit --disable-pip --no-deps -r requirements.lock
```

No SMTP, store requests, billing charges or public deployment are performed by these tests.
