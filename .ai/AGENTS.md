# CoachOS / GymMane — Mandatory AI Instructions

These rules apply in every AI coding session and override generic coding habits. The repository currently contains the upstream GymMane Flutter application; CoachOS-specific changes must be deliberate and incremental.

## Non-negotiable rules

- Start every task by checking the current branch, working tree, relevant source, tests, and these instructions.
- Work on `integration/coachos` or a clearly scoped child branch. Never commit, push, or merge to `main` unless the owner explicitly asks.
- Preserve upstream GymMane behavior and appearance unless the requested task explicitly changes them.
- Do not perform broad rewrites, mass formatting, dependency upgrades, migrations, renames, or architectural changes as side effects.
- Do not invent product requirements, data, API behavior, test results, or compatibility claims. Inspect and verify.
- Prefer the smallest complete change. Keep unrelated files untouched.
- Never delete, replace, or weaken existing tests just to make a change pass.
- Do not expose secrets, tokens, personal data, or local configuration. Never commit credentials or generated machine-specific files.
- Do not claim a build, test, browser preview, or device test passed unless it was actually run and its result inspected.
- If a requested change risks data loss, breaks platform support, changes licensing obligations, or requires a product decision, stop and explain the issue before proceeding.
- Ask for approval before changing established architecture, introducing a backend/network dependency, changing data formats, or making a destructive migration.

## Session start checklist

1. Read this file and the relevant `.ai/*.md` documents.
2. Inspect `git status`, current branch, recent commits, and repository diff.
3. Identify the exact screen, state, model, persistence service, platform bridge, and tests involved.
4. Trace existing behavior before editing; do not infer architecture from filenames alone.
5. State a short implementation plan for non-trivial work. Review first when the user asks for review before changes.
6. Implement in small, reviewable steps.
7. Run formatting, analysis, targeted tests, and broader checks appropriate to the change.
8. Inspect the final diff for unrelated changes, regressions, secrets, and generated artifacts.
9. Report exactly what changed, what was tested, what was not tested, and the branch/commit.

## Product direction

- CoachOS is the intended product; GymMane is the upstream codebase/base being evaluated and adapted.
- Keep the current app runnable while CoachOS capabilities are introduced.
- Initial product priority is an offline-first mobile experience. Do not assume a backend is required for basic training, program creation, logging, or progress.
- A future online coach/trainee experience may be added after an explicit architecture decision. Keep boundaries that make this possible, but do not build speculative infrastructure.
- Preserve the ability to preview UI changes quickly in Flutter Web where the relevant feature is supported. Web preview is not a substitute for Android native validation.
- Android is the first-class delivery target. Keep iOS compatibility in mind and treat Wear OS as a distinct companion experience sharing appropriate domain logic—not as an identical phone UI.

## Communication

- The owner prefers concise, direct communication and visible progress.
- Explain trade-offs in practical terms. Avoid unrelated theory.
- Do not say work is complete while a required build/test/verification step remains.
- Never silently reinterpret a request or make an irreversible product decision.
