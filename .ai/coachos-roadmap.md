# CoachOS Product Direction and Integration Roadmap

This document records the currently agreed direction. It is not permission to implement every future phase immediately.

## Product goal

Adapt the GymMane Flutter foundation into CoachOS while retaining the useful training, logging, and progress capabilities. CoachOS should ultimately support both trainee and coach workflows, with a mobile-first, offline-capable experience.

## Confirmed priorities

1. Preserve the existing GymMane baseline while the integration foundation is established.
2. Android is the first delivery target.
3. Use Flutter Web from the same codebase for rapid UI preview wherever supported; do not build a separate web product to later replace it.
4. Keep iOS compatibility in architecture and shared code, while recognizing upstream iOS is currently marked in progress.
5. Treat Wear OS as a separate companion interface sharing suitable domain logic and data contracts.
6. Keep core workflows offline-first and local-first.
7. Do not introduce backend, authentication, or online coach/trainee features until the owner explicitly approves the scope and architecture.

## CoachOS capabilities to evaluate and integrate

- In-app creation and management of training programs.
- Weekly plan/calendar and day-based workout structure.
- Daily workout execution, set checklists, notes, and session history.
- Progress charts based on actual recorded data (volume, reps, load, consistency, and other valid metrics).
- Exercise catalog and custom exercises.
- Coach/trainee workflows and communication in a later online phase.
- Data export, backup, and safe restoration.

## Product behavior principles

- Program creation should be available inside the app, not require a coach or external API.
- Daily logging should be fast and usable offline.
- Progress metrics must be calculated from actual user logs. Never invent or estimate missing records.
- Preserve workout history and user-created content through upgrades and migrations.
- Prefer clear, direct UI and consistent interactions across platforms; adapt layouts to the platform rather than forcing identical navigation everywhere.
- Any change to training semantics, exercise prescription, set structure, or historical data requires careful compatibility review.

## Phasing

### Phase 0 — Baseline and technical audit
- Confirm upstream baseline, app entry points, state model, persistence, routing/navigation, localization, tests, Web readiness, Android readiness, iOS status, and Wear architecture.
- Document blockers and platform-specific dependencies.
- No visual/product redesign during this phase unless explicitly requested.

### Phase 1 — Integration foundation
- Establish this branch and persistent AI instructions.
- Keep upstream app runnable.
- Add only approved CoachOS-specific foundations with tests and documentation.

### Phase 2 — Offline-first CoachOS workflows
- Program builder, weekly planning, daily workout logging, exercise management, history, and progress.
- Validate on Android and use Web preview for rapid iteration when supported.

### Phase 3 — Companion and platform completion
- Evaluate Wear OS companion workflows and iOS compatibility.
- Do not claim platform parity without builds and feature tests.

### Phase 4 — Optional online coach/trainee system
- Only after a separately approved product and technical design.
- Define identity, roles, permissions, sync, conflicts, security, privacy, and data migration before implementation.

## Scope control

The roadmap is a guide, not a license to make assumptions. For any unclear priority or behavior, ask one focused question rather than silently choosing.
