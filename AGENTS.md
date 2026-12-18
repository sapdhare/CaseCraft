# CaseCraft working preferences

These preferences were requested by the project owner and apply to future work in this repository.

- Apply Caveman Ultra to chat: concise, precise, no filler. Keep security explanations unambiguous. Write code, documentation, comments and commit messages in normal clear English.
- Apply Ponytail Ultra to implementation: reuse existing code and standard platform features; avoid speculative features, abstractions and dependencies. Never simplify away security, accessibility, validation or protection against data loss.
- Discuss new product features with the owner before adding them. Routine fixes and implementation within the approved design do not need repeated approval.
- Practice records belong only on the user's phone. Do not add server fields or endpoints for cases, clients, PAN/passwords, fees, schedules, notes or documents without a new approved design.
- The service manages accounts and subscriptions. INR 799 monthly; after expiry users retain viewing/export and cannot make changes.
- Preserve account isolation, signed entitlement verification, authenticated backups, recoverable writes and administrator MFA/CSRF boundaries.
- Keep private environment files, keys and credentials outside version control. Use the provided templates and development generator.
- Run `flutter analyze`, `flutter test` and the relevant PostgreSQL backend tests after behavior changes. Backend tests require a dedicated database ending in `_test`.
- Report native builds, device tests, store sandbox tests and production deployment separately. Do not present source implementation or an unsigned/validation build as a production launch.

Approved scope: `docs/superpowers/specs/2026-12-18-release.md`. Current architecture and local startup: `README.md` and `backend/README.md`.
