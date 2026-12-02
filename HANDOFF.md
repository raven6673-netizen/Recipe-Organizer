# Development handoff
Approved requirements are in README.md. Initial Flutter navigation scaffold only; no functional recipe or pantry module yet.
Next: verify CI; generate and commit Android and Windows platform runners using Flutter tooling; pin SDK and dependencies; implement recipe schema, migrations and repository tests before UI editing.
Cloud: proposed Supabase; enforce row-level household membership and private storage, transactional inventory operations, offline outbox and conflict recovery. No live backend provisioned.
AI: capability-based provider adapters, official subscription sign-in only after provider-specific terms and supported authentication are verified; optional API keys, Ollama and custom endpoints. Never embed shared secrets. No AI integration verified.
Release: signed APK and Windows installer; validate signatures and version before update. No signing or store accounts configured.
Do not claim tests or builds passed without evidence. No license chosen yet; obtain owner approval before adding one.
