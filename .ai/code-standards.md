# Code Standards

## Follow the existing project first

- Use Dart and Flutter conventions already present in the repository.
- Respect `analysis_options.yaml`, `flutter_lints`, existing naming, state-management patterns, localization, and widget composition.
- Current formatter configuration sets a 110-character page width, prefers single quotes, and does not require trailing commas. Verify before applying formatting.
- Do not impose a new architecture or style system across unrelated files.

## Dart and Flutter

- Prefer small, cohesive widgets and focused pure functions.
- Keep business rules and calculations outside presentation widgets when the existing architecture permits.
- Avoid duplicate sources of truth and hidden mutable state.
- Use explicit types and meaningful names; avoid `dynamic` and unnecessary casts.
- Handle loading, empty, success, and error states intentionally.
- Dispose controllers, streams, focus nodes, and other owned resources correctly.
- Avoid expensive work in `build()`; cache/derive data according to established project patterns.
- Keep animations smooth and respect reduced-motion/platform considerations where applicable.
- Use existing theme tokens and shared components; do not scatter arbitrary colors, spacing, or typography.
- All user-facing strings must use the project's localization system and corresponding ARB entries. Never add hard-coded UI copy where localization is expected.
- Do not add comments that merely restate code. Document non-obvious constraints or rationale when useful, even if upstream style discourages comments; keep documentation concise.

## Dependencies

- Prefer existing dependencies and platform APIs.
- Before adding a package, verify maintenance, license, platform support, Flutter/Dart compatibility, size, and whether the feature can be implemented with current dependencies.
- Do not upgrade packages opportunistically. Pin/constraint changes require a clear reason and compatibility checks.
- Update lockfiles only as a consequence of an intentional dependency change.

## Tests

- Add or update tests for behavior changes, especially calculations, state transitions, persistence, import/export, and regressions.
- Prefer deterministic tests and real domain fixtures. Never fake production statistics or silently substitute sample data.
- Keep tests meaningful; avoid asserting implementation details unnecessarily.
- Run targeted tests first, then the full suite when practical.
