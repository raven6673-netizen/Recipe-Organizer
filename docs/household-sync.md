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

## Cloud household access (server only)

The development migration adds household creation, renaming, and a member
roster. All members have the same permissions. Signed-out requests, anonymous
Auth users, and nonmembers cannot read another household. Only a verified
signed-in member can create a single-use invite. Codes expire after 24 hours;
they are returned once and only their hashes are stored. Share a code privately
with the intended person: it is a bearer code, not an email-bound invitation.
Members can revoke a pending invite or leave without deleting household data;
the last member cannot leave through the app flow.

The migration is not deployed and the app has no cloud connection yet. CI
checks the SQL against disposable PostgreSQL using a minimal Auth substitute.
Before using the migration with private data, verify actual Supabase Auth,
PostgREST, API schema settings, logging of request bodies, account deletion and
invitation delivery on a dedicated staging project. Do not expose the
`recipe_household_private` schema. The Auth substitute must never be applied
to Supabase. Recipes, pantry items, photos and preferences are not sent or
stored by this migration.

## Shared-household app preview

Open **Household → Shared households preview**. The default build is an
in-memory demo, uses no cloud connection, and never attaches a local profile.
Try Alex, create an invitation for Sample kitchen, copy the code, switch to
Sam, and join by pasting the code. Leaving the demo clears the demo state.

The email/password staging screen is only enabled in builds configured with
both `RECIPE_STAGING_SUPABASE_URL` (a hosted Supabase project origin) and
`RECIPE_STAGING_SUPABASE_PUBLISHABLE_KEY` via `--dart-define`. Both values
must refer to the same dedicated staging project. Do not ship this configuration
against production or embed service-role keys. The app keeps the access token
in memory only. It discards the refresh token, and requires sign-in again
after the session expires or the screen closes. Cloud requests use the account
token and never have access to local profiles or SQLite records. No external
invite messages are sent by the app.

Before enabling a staging build: apply only the migration (not the SQL test
shim), create two email/password test users, and verify sign-in, distinct
household lists, invite redemption and sign-out in the staging service. Do
not enter a real household account into a test build. Google and Microsoft
sign-in, secure session persistence, account setup, and record sync are not
part of this preview.

## Versioned record journal (server only)

The second migration adds a small text-only staging contract, with no app
upload. Recipes accept title, ingredients, and steps. Pantry items accept name,
quantity, and unit. Attachments, saved label images and other fields are not
part of this contract. This protects the format, not the contents of free text:
use synthetic examples only until staging and user consent are in place.

For each change, the client supplies a record UUID, an operation UUID, an
expected revision, and either a full replacement payload or a delete.
Start a new record with expected revision 0. A matching revision is applied
atomically with a journal entry. A mismatched revision returns `conflict`;
the app must show the newer version and ask which edits to keep. Repeating an
already accepted, identical request returns `replayed` without adding a
journal entry. Do not reuse operation IDs for different edits.

Read changes by household and `change_cursor` ascending, after the last
successfully saved cursor. Keep a separate cursor for each household and
persist applied changes and the cursor atomically. Deletions are recorded as
tombstones; a user can recover an older payload by intentionally putting it
back against the current revision. Historical versions retain their payload
and the actor ID, so retention and account-deletion behavior need a separate
review before production. There is no live deployment or record upload. The app's offline sync demo has a
simulated queue and conflict screen, not a production sync client.

## Offline conflict demo (app preview)

Open **Household → Offline sync demo**. Queue a quantity edit for the sample
item, simulate another device changing it, enable the simulated connection,
and tap **Sync now**. The demo shows both quantities before asking which to
keep. **Keep my edit** queues a new operation based on the reviewed revision;
tap **Sync now** again to send it. If the shared version changed again, the
demo asks again. **Keep shared edit** drops only the sample queued edit.

The demo uses a dedicated, on-device SQLite file. A queued edit persists
across closing and reopening the app. The optional **Simulate lost reply**
action commits the simulated edit but leaves the queued operation in place;
retrying the same operation does not duplicate it. **Reset demo** clears only
synthetic data. None of these controls connects to a cloud service, changes
local household data, or stores personalized records.

## Staging record sync client (not connected to local profiles)

The app now has a reusable client and SQLite cache for the text-only staging
contract. It partitions cached records, queued edits and cursors by Supabase
project, signed-in account and cloud household. Each page is validated, applied,
and checkpointed in one transaction. Lost acknowledgements keep the original
operation ID. Conflicts stay in the queue until the user reviews the current
copy; preserving an edit creates a new operation against that revision.
A session handle stops working after sign-out or a new sign-in.

This client is not wired to an app screen, background job, or local household
database. The only exercised connections are fake transports with synthetic
data. The existing offline demo stays separate. Before exposing live cached
records, add membership revalidation when opening shared data, an account
sign-out/cache policy, and an explicit enrollment and upload screen. If
membership is lost, block viewing or uploading and handle pending changes
without silently discarding them.

## Disposable two-account integration check

The [local integration workflow](../.github/workflows/household-staging.yml)
starts Supabase locally on a GitHub runner, applies both application migrations
and runs a Dart smoke test with two disposable Auth accounts. It does not link
a hosted project or use the Auth shim. The app client calls real local Auth and
PostgREST through a loopback-only transport. The check covers sign-in,
outsider denial, single-use invitations, a conflicting edit, replay after a
lost reply, deletion, and session invalidation. Temporary keys and logs stay
on the runner and are not uploaded.

To rerun on an isolated checkout with Docker, Flutter and the
[Supabase CLI](https://supabase.com/docs/guides/local-development/cli/getting-started),
initialize a fresh local project with `supabase init`, then `supabase start`.
Run `flutter pub get`. With a private temporary file, redirect
`supabase status -o env` into that file and pass its path to
`dart run tool/check_household_staging.dart`. Use a fresh local stack, never a
hosted service. Delete the file and stop the disposable stack when finished.

This check does not validate a hosted tenant, Google or Microsoft OAuth,
membership revalidation for the eventual live cache screen, or onboarding and
upload consent. It does not alter the Android preview.

## Opt-in sharing review (sample-only app preview)

Open **Household → Share review demo**. Choose a sample source and destination,
then explicitly select records. Nothing is selected automatically. Changing
either household clears the selection so approval cannot carry across a
destination or source change. The review shows the exact text and quantities
that will be copied and requires confirmation again. Copying is sample-only,
doesn't overwrite previous entries, and is reset when the screen closes.

The plan is an immutable snapshot, not standing consent to future sync.
There is no pantry or cookbook access in the preview. Before wiring live
enrollment, map stable local and cloud identities, revalidate membership and
the approved payload, and test partial upload recovery and safe sign-out.
Photos, scanned package text, allergen preferences, and unselected records
are outside this text-only contract.

## Cloud gates before syncing private data

- Add opt-in account setup (email/password, Google, Microsoft); persist
  sessions using OS-backed secure storage. Keep the offline app usable while
  signed out. Never embed a service-role credential.
- Wire the tested household and invite endpoints into the app. Test against
  actual staging sign-ins before connecting a real household. New tables for
  recipes, pantry items and photos will need their own isolation tests.
- Build the offline change queue and conflict/recovery screens. Verify
  staging sign-in, record ordering and retries with two test accounts and
  synthetic data. Review retention, member departure, and account deletion.
- Require a deliberate choice of the local profile and destination before
  uploading existing records. Offline-only profiles must remain offline.
