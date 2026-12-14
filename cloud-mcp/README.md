# coahOS cloud MCP (Vercel private beta)

Independent deploy root. The Dart engine files are a snapshot of the tested
native MCP at 90658bb6994087a1b6faf1aebdf16f7114a52cfa. The build downloads and
verifies the official Dart 3.11.5 SDK and compiles a stateless subprocess. The
Node function never sends Blob credentials to that subprocess. Only the
authenticated account's JSON is passed, and a fresh temp directory is removed
after execution. The only durable state is private Vercel Blob, using consistent
reads and conditional writes with ETags.

The public URL is https://coahos-mcp.vercel.app/mcp. There are 27 native training
tools. OAuth supports PKCE S256, the exact stable ChatGPT callback and CIMD
public-client identity, issuer/resource binding, persistent hashed opaque
tokens, rotating refresh tokens, replay detection, cookie-independent signed per-form consent transactions, explicit read/write scopes
and revocation. No account keys are sent to ChatGPT. The dashboard provisions
bounded beta accounts using randomly generated 256-bit account keys. Keys are
shown once; there is no password recovery or verified email identity. Signup
is globally bounded at 100 total, 25/day and 5/day per source. This is a
limited beta, not a fully reviewed public identity system.

Native JSON backup upload/export is explicit, revision protected, and capped at
3 MB. This transfers a cloud copy, not real-time Android sync. Keep the original
phone backup. Do not treat routine bundles as full backups. Remote deletions
of training records and measured/route log editing remain excluded for the
existing sync and timing reasons. No private backup is uploaded automatically.

Run `npm install` and `npm run build` on Linux. Tests use synthetic data in
a memory CAS store; no real user data is sent to CI. Deployment uses the
separate coahos-mcp Vercel project and private Blob token injected by Vercel.
Account removal is explicit: it revokes all grants, removes the stored cloud
training JSON and display name, and keeps only non-content tombstones. Provider
retention/cache policies may apply. It does not modify the local phone.
Before wider release: independent auth/security review, reliable account
recovery, operational monitoring/quotas, actual ChatGPT
consent and Android-native sync verification.
