# Architecture and Platform Strategy

## Verified repository baseline

At the time these instructions were created, the repository default branch was `main`, and the project metadata showed:

- Flutter application, Dart SDK constraint `^3.11.5`.
- Flutter package version `2.7.0+18`.
- Main application source under `lib/`; supporting sync package under `packages/sync/`.
- Platform directories include `android/`, `ios/`, `web/`, and `wear/`.
- A `server/` directory and self-hosting/deployment files exist.
- README describes Android as supported, self-hosted Web as supported, Wear OS as beta, and iOS as in progress.

These are repository observations, not a guarantee that every feature works identically on every target. Re-check the current code and upstream changes before relying on them.

## Shared-code principle

- Treat Flutter/Dart as the current application stack. Do not introduce React Native, Kotlin UI, a second web frontend, or another framework without explicit approval.
- Prefer one Flutter application and shared domain/UI code where platform support allows it.
- Web preview and Android release should be built from the same Flutter source tree. Do not create a parallel web-only implementation of product features.
- Share domain models, validation, calculations, state transitions, and business rules.
- Isolate platform-specific behavior behind small interfaces/adapters (for example storage, notifications, file access, widgets, health integrations, watch communication).
- A platform adapter is not permission to duplicate the whole feature. Keep the shared contract stable and implement only the platform-specific edge separately.
- Do not assume Flutter Web supports a native plugin merely because that plugin works on Android.

## Platform roles

### Android
Primary delivery platform. Keep Android builds viable throughout development, not only at the end. Validate native bridges, permissions, background behavior, notifications, storage, and device-specific integrations on Android.

### Web
Use Flutter Web as a rapid UI preview and supported self-hosted target. Confirm each feature's web support before relying on it. Browser storage, file APIs, service workers, hosting paths, and security constraints differ from Android. A successful web preview does not prove Android correctness.

### iOS
Keep shared Dart code and dependencies compatible where practical. The upstream README describes iOS as in progress; do not promise full iOS support or add iOS-only complexity without validating the actual project configuration and plugin support. Validate with an iOS build when the environment permits.

### Wear OS
Treat `wear/` and watch-specific Android code as a companion surface. Reuse domain models and workout/session rules where appropriate; do not force phone navigation or layouts onto the watch. Validate phone-watch communication, offline behavior, battery implications, and watch-specific lifecycle.

## State and persistence

- Trace the existing state owner and persistence flow before changing them. The upstream contribution guide identifies `FitState` as a central source of truth; verify its current implementation before modifying.
- Keep UI widgets from owning durable business rules or directly managing unrelated storage concerns.
- Use repositories/services and explicit boundaries for persistence and platform services.
- Preserve offline behavior and local data integrity as a default.
- Any future sync/backend work must define conflict handling, identity, authorization, retries, schema/versioning, and offline queue semantics before implementation.
- Do not add a remote dependency to a local workflow unless the owner explicitly approves it.
- Data migrations must be versioned, reversible where possible, tested against existing user data, and documented.

## Architecture decision records

For significant decisions, add a short ADR under `.ai/decisions/` (create the directory only when needed) with: context, decision, alternatives, consequences, date, and status. Do not create an ADR for routine implementation details.
