# CaseCraft

Flutter legal practice management for Android and iOS, with a Flask/PostgreSQL subscription service, public website and protected admin panel.

## Data boundaries

Practice records stay in an encrypted, account-specific database on each phone. Cases, client details, PAN/passwords, fees, notes and schedules are never sent to the service. Accounts do not synchronize practice records between devices.

The backend stores account identities, hashed credentials, revocable sessions, subscription ownership and administrative events. Administrators cannot inspect practice records. Email/password recovery restores service access, not lost phone data.

## Application

- Court cases, income-tax matters and other matters; search and status filters.
- Hearing updates, court-transfer history, disposal and dated fee payments.
- Recurring schedule, overlap checks and local reminders with generic notification content.
- Optional device authentication, background privacy cover and protected secret disclosure.
- AES-256 encrypted local stores, device-bound secure keys and password-encrypted portable backups.
- Account sign-in, verification/recovery, store purchase/restore and signed offline subscription access.
- INR 799 monthly. Expiry blocks changes while preserving viewing and encrypted backup/export.

## Development

Use Flutter **3.50.2**, Python **3.13** and PostgreSQL **17**. Backend setup, APIs, migrations and deployment details are in [backend/README.md](backend/README.md).

```powershell
python -m venv .venv
.venv/Scripts/python -m pip install -r backend/requirements-dev.txt
.venv/Scripts/python backend/tools/setup_dev.py
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter run --dart-define-from-file=config/dev.json
```

The development configuration points the Android emulator to `10.0.2.2:5000`. On a physical test phone, use your development host's reachable address and keep local HTTP limited to debug builds. Release builds require HTTPS. Start the backend before sign-in; configure local PostgreSQL as described in its README.

The generated private `.env`, signing key and demo credentials are ignored by Git. `.env.example` and `config/release.example.json` are safe configuration templates. No public hosting or store account is assumed.

## Android

```powershell
flutter build apk --debug --dart-define-from-file=config/dev.json
```

Release builds require a publisher-owned upload key configured through `android/key.properties` (see the example). Debug signing is never substituted for production signing. Build the store bundle with:

```powershell
flutter build appbundle --release --dart-define-from-file=config/release.json --obfuscate --split-debug-info=build/symbols
```

The provisional package ID is `com.casecraft.app`. Confirm publisher ownership and availability before first store upload. Keep the upload key, passwords and symbol files private and backed up.

## iOS

The iOS Xcode project is included, with iOS 15 minimum deployment, Face ID usage description, private app-switcher cover and local backup exclusions. Flutter resolves native plugins during build.

On a Mac with Xcode:

```bash
flutter pub get --enforce-lockfile
flutter build ios --release --no-codesign --dart-define-from-file=config/release.json
```

For an iOS simulator connected to the local backend, use `flutter run --dart-define-from-file=config/ios-dev.json`. The development generator creates this configuration.

An installable/signed IPA requires the publisher's Apple Developer team, provisioning and signing on macOS. The provisional bundle ID matches Android. Store screenshots, privacy declarations and purchase sandbox verification require the final publisher configuration and devices. Windows analysis/tests do not prove a native iOS build.

## Subscription behavior

Apple/Google verify purchases on the backend; the app cannot grant itself access by reporting a price or expiry. Store product IDs default to `casecraft_monthly`. Entitlements are Ed25519-signed and bound to the account. Offline edits last until the verified expiry; reconnect to obtain renewal status. Refund/suspension changes cannot take effect on an offline device instantly. A clock rollback beyond the recorded tolerance requires reconnection/correct device time.

Signing out retains the encrypted account workspace. Another account gets a separate workspace. Existing offline records can be explicitly claimed once, after device authentication. Deleting an account cannot recreate its old identity; export a backup before deleting it. Old plaintext JSON exports are intentionally not accepted by encrypted restore.

## CI and verification

The build workflow runs Flutter analysis/tests, an Android development build, a macOS unsigned iOS build, PostgreSQL migration checks and backend security tests. The separate Android release workflow requires publisher-owned secrets and production configuration. Nothing is automatically deployed or published.

Final external dependencies: publisher/support identity, domain, hosting/SMTP, Apple/Google developer accounts, product configuration and signing. Until those are configured and native/store sandbox tests pass, this is a locally testable implementation, not a publicly launched release.
