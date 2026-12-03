# Recipe Organizer

Offline-first Android and Windows household cookbook and kitchen manager. Public source, private household data.

## Approved scope
- Flutter/Dart, Drift/SQLite local storage, proposed Supabase cloud backend.
- Camera, photos, PDF, website and manual recipe imports; preserve originals and require review of uncertain OCR. Separate AI suggestions from original instructions.
- Custom printable recipe cards (4x6, 5x7, letter and custom sizes), US/metric conversion, scaling, cooking/baking steps, tips and substitutions.
- Pantry quantities, expiration, locations; manual, barcode, receipt and photo input; confirm deductions after cooking. Free barcode databases with optional paid providers.
- Saved, web and AI recipe discovery; weekly meal planning, shared groceries, expiration notifications, ratings, favorites, estimated nutrition, dietary/allergen filters, voice cooking, timers, notes, revisions, duplicate detection, equipment inventory, grocery prices and meal costs, backup/restore and family collections.
- Multiple households, invitations and switching; equal member permissions, change attribution and recovery; email/password, Google and Microsoft authentication.
- Original and user-uploaded recipe photographs only.
- Light, dark and system themes; warm linen, sage, terracotta and honey; airy editorial cookbook aesthetic, no AI-style visuals.
- Google Play and signed Android APK; Windows installer with verified automatic updates.
- Optional AI: OpenAI, Claude, Gemini, Ollama and custom compatible endpoints; personal and household credentials. Prefer officially supported subscription authentication where permitted; never assume consumer subscriptions cover API use. No cookie reuse or unofficial authentication bypass. Paid fallback requires consent.
- Offline core functions; online AI and cloud sync. Free where possible.

## Milestones
0.0.1 foundation; 0.1 cookbook/PDF; 0.2 imports/AI; 0.3 pantry; 0.4 household sync; 0.5 cooking assistant/planning; 0.9 beta; 1.0 production.

## Security
Never commit secrets, signing keys, household data or private photos. Use OS-backed credential storage and server-side access controls. Shared keys must stay server-side. Require household isolation, recoverable edits, idempotent sync, signed updates and migration tests. AI output must not silently alter original quantities, temperatures or times.

## Status
The 0.4 development phase starts with [local household profiles](docs/household-sync.md). The app keeps each profile’s cookbook, pantry and allergen preferences separate on the device. A server-side migration adds cloud household membership and invite rules for testing. The app is not connected to a cloud service, and accounts, invitations and synchronization are not enabled in the app yet.
