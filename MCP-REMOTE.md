# coahOS remote training MCP — development preview

The existing read-only stdio GymMane MCP remains unchanged. This optional server
uses the existing self-hosted Dart server and its native per-account state.
Android's offline workflows are unchanged.

## Current tools

- Exercises: list/search/get the built-in catalog (generated from the actual
  Flutter catalog) and custom exercises, create/update custom exercises,
  list/create equipment categories.
- Routines: list/get/create/update the native template, including unique
  exercise slots, sets, reps, optional loads in kg, equipment, per-side/pair
  execution, groups, sections, rest, chains and alternatives.
- Programs: list/get/create/update saved weekly plans and activate a plan.
  Activation preserves the previous schedule; it does not switch off rotation.
- Workouts: list/get, create historical manual logs from actual completed
  sets, edit existing manual logs without changing their timestamp. Expand
  a routine into ordered set targets, then create/edit date-only structured
  historical logs with confirmed actuals and preserved original target snapshots.
- Reports: overview, exercise history, recorded external-load volume, working
  sets by muscle, heaviest recorded set, and bodyweight history.

All mutation tools require an exact state revision returned by a read. A
concurrent write returns a conflict rather than overwriting the latest state.
The server stores native state; it does not pretend a phone has synced
immediately. A planned set is not proof of a completed set.

The existing app format has no cross-device per-record revision/tombstone
protocol. The existing ZIP sync still resolves independently edited records
using the current merge policy. No remote delete is exposed in this preview
because a stale offline backup can resurrect a deleted record. Measured routine logs and route logs must still be edited in the app to preserve timings. Manual workout end timestamps use the actual local wall-clock timestamp supplied by the user; date-only routine logs use an explicitly labeled internal sort anchor instead. Route coordinates are not returned by the MCP. Reports label
external kg × reps and do not infer missing bodyweight or assistance.

## Run and verify

Requirements: Dart 3.11.5 or compatible, Node for the generated catalog check,
and the existing self-host configuration. Tests use synthetic data only.

```sh
node scripts/generate_mcp_catalog.mjs --check
cd server
dart pub get
dart test
dart run bin/server.dart
```

By default remote MCP is disabled. To enable it in an isolated test environment:

```sh
export GYMMANE_HOST=127.0.0.1
export GYMMANE_DATA=/path/to/isolated-test-state
export GYMMANE_WEB=/path/to/existing/web/build
export GYMMANE_PASSWORD='<generate a unique strong password>'
export COAHOS_MCP_ORIGIN=https://mcp.example.com
export COAHOS_MCP_CLIENT_ID=coahos-chatgpt
export COAHOS_MCP_REDIRECT_URI=https://chatgpt.com/connector_platform_oauth_redirect
# Optionally configure a generated confidential client secret (32+ characters)
# using the deployment's secret management. Do not commit credentials.
dart run bin/server.dart
```

Use the exact HTTPS callback shown in ChatGPT's plugin management page if it
differs from the example. Terminate TLS at a trusted reverse proxy; do not make
the underlying HTTP port publicly accessible. For an existing shared server,
provision a different strong password for each account with GYMMANE_PEOPLE.
The login identifier is the existing person's slug; a single-user server uses
`owner`. The app and server must already have the account's data synchronized
using their supported self-host/backup mechanism.

In ChatGPT's Plugins interface create a custom MCP server using the HTTPS URL
`https://mcp.example.com/mcp`, OAuth (mixed discovery if offered), and the
preconfigured client ID and secret if one was configured. Request
`training:read training:write` for full use or only `training:read` for reports.
The user signs into their own account and consents. No unauthenticated tool
returns personal data.

## Security and deployment status

This is a **single-process development preview** of remote OAuth for
admin-provisioned existing accounts, not a public self-registration product.
The flow has exact registered callbacks, authorization code + S256 PKCE, a
short-lived browser CSRF challenge, account-bound opaque access tokens,
explicit scopes, hashed in-memory token keys, expiring rotating refresh
tokens, replay detection, revocation, and rate limiting. Access tokens are
not accepted by the legacy raw state API. MCP cannot choose an account from
tool arguments. The preconfigured client is not open dynamic registration.
Tokens are invalidated on server restart. Production requires independent
security review, managed persistent hosting and TLS, a persistent reviewed
identity/authorization service (or established provider), privacy and account
provisioning/revocation controls, operational monitoring and real phone-sync
verification. Do not expose a developer workstation or real user backups
publicly to test this preview.

The current server has one authoritative StateStore process per account.
Multiple replicas sharing its file directory are unsupported. Existing
daily state history is retained; no new state schema or destructive
migration is introduced.

See `.github/workflows/remote-mcp-checks.yml` for server tests on Linux and
Windows, compilation, and Flutter import compatibility tests.
