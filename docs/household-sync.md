# Household sync milestone (0.4)

The first preview implements **local household profiles**, not cloud membership.
Create and switch profiles from Household → Local households. Each profile has
its own cookbook database (including deleted recipes), pantry database
(including scanned labels and linked manufacturer information), and saved
allergen watch selection. No records are moved or uploaded.

`My kitchen` always keeps slot zero, the original SQLite files and preference
key. Only that profile may import the legacy single-cookbook preference.
Additional profiles start empty with the default allergen settings. Slot
identifiers are never reused and must not be used as cloud identifiers.
Profiles separate organization on one device; they do not lock another person
with access to that device out of the app.

This development APK is installed as a separate Android app and does not
access another installation's data. The existing app should stay installed.

## Cloud gates before syncing private data

- Add opt-in account setup (email/password, Google, Microsoft); persist
  sessions using OS-backed secure storage. Keep the offline app usable while
  signed out. Never embed a service-role credential.
- Add isolated cloud households, equal member permissions, invitations and
  membership enforcement on the server. Verify anonymous users and members of
  another household cannot read or write any records or photos.
- Introduce global record identifiers, versioned changes and deletions,
  idempotent retries, and conflict recovery with actor attribution. Test with
  synthetic data on two test accounts before connecting a real household.
- Require a deliberate choice of the local profile and destination before
  uploading existing records. Offline-only profiles must remain offline.
