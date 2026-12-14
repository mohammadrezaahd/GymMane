# Android cloud 0.3.0 beta

- Keep the existing package ID, v1 native store, offline workflows and owner-managed signing. The Android phone cloud feature is opt-in. Wear and iOS are unchanged.
- Create/sign in with the existing account-key credential, encrypted with an Android Keystore AES-GCM key. No credentials in Flutter preferences, exports, URLs or logs.
- Only a documented training-field projection is uploaded: routines, programs, completed workouts, custom exercises, equipment, bodyweight and training settings. Photos, health, nutrition and other device data are not uploaded by phone sync. The web and legacy MCP retain the same cloud data and OAuth issuers.
- First connection requires explicit choice. Both directions use separate last-synced digests, the server revision and CAS. Simultaneous changes require review; preserve recovery JSON before replacing either copy. Active workouts defer sync. The phone polls while foregrounded and resumes on open, not via a persistent background service.
- Preserve local native data on sign out or server failure. Revoke ChatGPT separately. The account key is the only recovery credential. This is a private beta, not a public directory submission.
- Existing server account import supports a narrowly validated training_sync mode. The server preserves non-training fields and blocks active cloud workouts. Existing full-backup import is unchanged.
