# coahOS Android release contract

Initial development release: **0.1.0+1**. Android package ID:
**com.mohammadrezaahd.coahos**. The Flutter/Dart package and native Java namespace
remain gymmane/com.gymmane.app intentionally (internal compatibility only).
This is a distinct application from upstream GymMane. Browser local data and an
installed GymMane application's sandbox do not automatically transfer; use the
existing JSON/ZIP backup and restore flow. Do not uninstall a coahOS installation
to update it.

## Non-negotiable update rules

1. Preserve applicationId, the app-signing certificate and the local store key
   gymmane_v1. Preserve existing file paths, IDs and historical snapshots.
2. Increase versionCode for every distributed APK/AAB. Never reuse a released
   code or decrease it. Keep versionName in pubspec.yaml and About in sync.
   No ABI-specific code arithmetic. A universal APK and an AAB use the same code.
3. Before changing the storage schema, implement a forward migration and an
   automated fixture/round-trip test. Do not reset or silently drop old data.
   Test a real install-over-existing-data update with adb install -r, not
   uninstall/reinstall. Check routine sections/groups, Each/Pair, logs,
   measured intervals, settings, photos/notes and interrupted workouts.
4. Export a backup from the app before every test update; keep it outside the
   application sandbox and verify it restores. Android's system backup remains
   disabled as in upstream; explicit export is the recovery route.
5. The release task fails if signing is absent. The only exception is explicitly
   flagged **unsigned** CI candidates, which are not distributable installations.
   Never substitute the Android debug key or an upstream signing key.

## First app-signing key and CI setup (owner-controlled)

Create a unique RSA signing key on a trusted device using Android Studio's
Generate Signed Bundle/APK dialog or JDK keytool. Use a strong password and
at least 25 years validity. Retain two securely encrypted recoverable backups
of the keystore and its credentials in independent owner-controlled locations;
never commit them, paste them into an AI conversation, or store them as build
artifacts. Verify you can restore/open the backup. Record the public certificate
SHA-256 fingerprint. The owner decides the custody and recovery locations.

Create GitHub environment coahos-android-release, restrict it to the release
branch and configure the required approval gate where supported. Add the
owner-controlled keystore and credentials as environment secrets
COAHOS_KEYSTORE_BASE64, COAHOS_STORE_PASSWORD and COAHOS_KEY_PASSWORD.
Use a PKCS#12 keystore with exactly one private-key entry; apksigner selects
that entry without assuming the Windows certificate friendly name is its Java
alias. Set COAHOS_SIGNER_SHA256 to the known public certificate SHA-256
fingerprint as an environment variable. Do not reuse the original
GymMane release credentials. The signing job receives only the immutable
unsigned artifact from the tested build and checks the expected signer.

The Build & Release workflow creates unsigned universal APK/AAB artifacts on a
push to release/coahos-android. To stage a signed draft, dispatch that same
workflow on that branch with sign=true and tag=coahos-v0.1.0 (later versions use
their own tag). It requires both build and tests, rejects missing keys,
checks package/version/certificate, requires a versionCode higher than every previous coahOS release with the same signer, and emits checksums. The resulting signed
draft is not automatically published.

Before publishing, verify exact SHA and artifact checksum, perform Android
device acceptance (fresh install, backup import, Start/End/Rest, app process
restart, save/history, backup restore, install-over update using the same key
and increasing versionCode), and record the results. Maintain a ledger of every
distributed version code, tag, artifact SHA-256 and signer fingerprint.

## Future Google Play

The initial APK must use the app-signing identity which will later be enrolled
in Play App Signing. Choose the option to provide this existing app-signing key
to Google (rather than generating a different signing key), using Play Console's
secure export procedure. Use a separate upload key for AAB submissions.
The unsigned AAB candidate is not an upload-ready signed AAB. Recheck Play
policy, package availability, target SDK, 16 KiB native libraries and Android
permission/Data safety/Health Connect declarations before any Play publication.
Do not declare compliance without device and policy verification.

Upstream license and attribution: Based on GymMane by InlitX.
GPL-3.0-only; see LICENSE, ADDITIONAL_TERMS.md and CREDITS.md. Publish corresponding
source for every distributed binary, with the exact source tag/commit and
required notices. coahOS branding is a modification, not upstream endorsement.
