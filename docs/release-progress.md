# Release implementation ledger

Approved design: docs/superpowers/specs/2026-12-18-release.md; user confirmation in chat.
Ruling: proceed natively without another approval round; user explicitly instructed implementation.
Ruling: missing publisher/domain/store identities remain environment configuration, not invented facts.
Ruling: INR 799 monthly, no trial, no yearly plan, offline editing through signed expiry, read/export afterward.
Task 1: in progress.

Task 1: encrypted backup roundtrip/tamper/wrong-password checks pass; account-isolated storage and invalid restore tests pass. Native iOS privacy changes await macOS validation.
Task 2: PostgreSQL schema and Alembic upgrade complete; account API tests pass.
Task 3: store verification, signed entitlements and mobile integration implemented. Real store sandbox checks blocked by deferred developer accounts.
Task 4: website/admin implemented. MFA/CSRF/user-role/audit tests pass. Desktop and 390px website layouts inspected in browser.
Task 5: in progress. First Gradle download timed out; verified official distribution downloaded and wrapper cache prepared. Android build retry in progress.
Ruling: offline edits remain valid through signed paid expiry, not an arbitrary daily check. Reconnection is required for renewal/refund updates; documented limitation.
Ruling: use provisional com.casecraft.app identifiers pending publisher confirmation before first store upload.

Final review: independent source review identified restore/save interleaving and stale-session response races. Both have runnable regression tests; fixes pass targeted tests.
Ruling: native billing sandbox behavior, macOS/iOS compilation and production deployment configuration remain explicitly unverified because owner deferred required external accounts/hosting.
Task 5: Android debug APK and release AAB compilation succeeded. Release AAB used a temporary validation certificate and placeholder service configuration; it is not a production release.
Flutter analysis: no issues. Backend: 12 tests passing against PostgreSQL; Ruff clean; pip audit no known findings. Pub audit: 123 hosted packages checked, no known matches.

Final local verification: Flutter 22 tests pass, backend 12 PostgreSQL tests pass. Flutter analysis has no issues. Android debug build passes. Latest release validation build in progress; certificate is not publisher-owned and will not be shipped as production.
Final review rulings: external macOS/store/deployment checks remain blocked as explicitly deferred, not waived. No deferred source-review minor findings were reported. Review was focused source review, not a full independent security audit.
Additional regression fixes: signed online time repairs incorrect clock high-water marks; pending writes after workspace disposal do not notify dead UI; workspace authorization is bound to the original account.

Latest release validation: Android AAB succeeded after final source fixes. Temporary signing properties moved out of the repository; no production key is configured. Private environment/demo files are ignored. Staged source scan found no generated local credentials.
Task 1: source implementation complete; Flutter regressions pass.
Task 2: complete locally; PostgreSQL migration and account tests pass.
Task 3: source integration complete; store sandbox validation deferred until accounts are available.
Task 4: complete locally; website/admin tests pass and responsive public pages inspected.
Task 5: local Android compilation, analysis, automated tests, dependency checks and source review complete. macOS/iOS compilation, physical devices and store sandbox remain unverified external checks.
