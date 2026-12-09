# Development Workflow

## Branch policy

- Current integration branch: `integration/coachos`.
- `main` is the protected baseline for this work. Do not modify it directly.
- Use focused branches for substantial independent features, based on `integration/coachos`, and merge them back only after verification.
- Do not force-push or rewrite shared history unless explicitly approved.
- Keep commits small and descriptive; one logical concern per commit.

## Before editing

1. Confirm repository and branch.
2. Inspect working tree and existing diff; preserve user changes.
3. Read the relevant code and tests, then trace callers and data flow.
4. Check platform support and localization impact.
5. Identify regression risks and define acceptance criteria.

## While editing

- Make the smallest coherent change.
- Preserve existing UI and behavior outside the requested scope.
- Do not reformat unrelated files.
- Do not replace real behavior with placeholders, mocks, or hard-coded sample data.
- Avoid unrelated cleanup and dependency changes.
- If an assumption proves false, pause and report it rather than building on it.

## Verification

Run the most relevant checks available in the environment. Common commands include:

```bash
flutter pub get
dart format --set-exit-if-changed <changed-dart-files>
flutter analyze
flutter test
flutter run -d chrome
flutter run -d <android-device>
```

- Do not run `flutter pub get` merely out of habit if dependency resolution is not needed; it may change generated/lock files.
- Run web preview only when the feature and dependencies support Web.
- Run Android build/device validation for native or release-impacting changes.
- Run iOS/Wear validation when affected and when the environment supports it.
- If a command cannot run, report why. Never present an unrun check as passing.

## UI review

For visual changes:
- Inspect relevant screens at narrow and wide viewport sizes.
- Check loading, empty, error, and populated states.
- Check scrolling, keyboard/safe areas, text scaling, RTL/localization, and dark/light themes where applicable.
- Compare before/after and inspect for layout shifts, overflow, clipped content, and inconsistent spacing.
- Include screenshots or a clear visual verification note when possible.

## Completion report

Every completed task should state:
- Branch and commit SHA.
- Files/components changed.
- Behavior changed and intentionally unchanged.
- Tests/builds actually run and their outcomes.
- Platforms verified and platforms not verified.
- Known risks or follow-up work.

Never say "done" if the code was only edited but not validated.
