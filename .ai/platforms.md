# Platform, Storage, and Integration Rules

## Verify support per feature

Before using a plugin or API, inspect its current package documentation, platform declarations, implementation, and call sites. Record whether it supports Android, iOS, Web, and Wear OS. Do not infer support from the presence of a platform folder.

The current `pubspec.yaml` includes packages such as `audioplayers`, `file_picker`, `flutter_local_notifications`, `home_widget`, `image_picker`, `path_provider`, `share_plus`, `shared_preferences`, `url_launcher`, `video_player`, and a local `sync` package. Their support and behavior vary by platform and version.

## Platform boundaries

- Keep platform checks at integration boundaries, not scattered throughout domain logic.
- Prefer capability interfaces and explicit unsupported-state handling.
- Never call a platform channel on a target where its implementation is absent.
- Provide a graceful fallback or a clear disabled state when a feature is unavailable.
- Do not silently drop user data when a platform capability is missing.
- Test permission denial, cancellation, missing hardware, app resume, and process restart for native features where relevant.

## Persistence and offline-first behavior

- Local training workflows must remain usable without internet access.
- Do not make a network request a prerequisite for creating or editing a program, recording a workout, or viewing locally available history.
- Keep persistence behind the existing service/repository boundaries. Inspect the actual storage implementation before changing it.
- Browser storage is not equivalent to Android filesystem storage. Validate quotas, persistence, backup/export, and browser lifecycle.
- Do not put sensitive user data in logs, URLs, analytics, crash reports, or unencrypted temporary files.
- Backups/imports must validate format and version, handle corrupt input safely, and avoid overwriting existing data without clear user intent.

## Network and future sync

The upstream GymMane project documents a no-account/no-network privacy model. CoachOS may have a future online coach/trainee phase, but that is a separate product decision:

- Preserve upstream privacy/offline behavior unless the owner explicitly approves a CoachOS online feature.
- Do not add INTERNET permission, analytics, tracking, authentication, remote storage, or a backend as an incidental dependency.
- For an approved online feature, define consent, authentication, authorization, data ownership, encryption in transit, conflict resolution, retry/offline queue behavior, deletion/export, and server costs before implementation.
- Keep local-first workflows functional if the server is unavailable.

## Wear OS

- Verify the exact watch target and supported OS/API levels before changing native code.
- Keep watch interactions focused, glanceable, low-input, and battery-conscious.
- Use explicit, versioned message contracts between phone and watch.
- Handle disconnects, stale state, duplicate messages, and offline sessions.
