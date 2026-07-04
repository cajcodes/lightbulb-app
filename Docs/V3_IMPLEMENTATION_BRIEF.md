# Lightbulb V3 Implementation Brief

You are working on **Lightbulb**, a local-first iOS/iPadOS app for frictionless thought capture, invisible on-device organization, and helpful resurfacing. Read `README.md`, `Docs/FEATURE_OBJECTIVES.md`, and `Docs/V2_IMPLEMENTATION_BRIEF.md` first — V2's global constraints (raw input is sacred, user choices are law, local-first, tolerant schema migration, iOS 27 beta quirks) all still apply and are not repeated in full here.

Build with:

```zsh
DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer xcodebuild \
  -project Lightbulb.xcodeproj -scheme Lightbulb \
  -destination 'platform=iOS Simulator,name=iPhone 15 Pro Max,OS=27.0' build
```

## Where V2 left the app

V2 shipped: structured Foundation Models enrichment with `@Generable`, persisted meaning vectors (`NLEmbedding.sentenceEmbedding`), three-tier circuit assignment with a visible confirmation state, a circuits list → detail flow with in-place management and digests, a sectioned Inbox (Pinned / Needs a decision / Timely / Recent / Resurfaced-with-reasons), and search scopes with match context. The in-app loop — capture → organize → surface — now works.

**V3's theme: the app is a beautifully organized island.** Everything it knows is trapped inside one process on one device. It never speaks first, it can't be searched from outside, it can't survive a lost phone, and it has no presence on the Home Screen. V3 connects the island to the user's actual life. It also pays down foundations (persistence design, tests) that will otherwise cap everything else.

## Code map (V3-relevant)

| Area | File |
|---|---|
| Store: persistence (`save()` ~line 2317), merge, assignment, search | `Lightbulb/Services/LightbulbStore.swift` (~2,500 lines) |
| Enrichment, embeddings (`meaningVector` generation) | `Lightbulb/Services/EnrichmentService.swift` |
| Models — note `meaningVector: [Double]` inline on `LightbulbItem` | `Lightbulb/Models/LightbulbModels.swift` |
| App Intent (capture-only today) | `Lightbulb/Services/AppIntentCapture.swift` |
| Share extension (app group: `group.com.cajcodes.lightbulb`) | `LightbulbShareExtension/ShareViewController.swift` |
| Settings (no export/backup exists today) | `Lightbulb/Features/Settings/SettingsView.swift` |

---

## Workstream 1 — Foundations: persistence, performance, and a test target

*Blindspot: engineering health. Nothing here is user-visible, but every other workstream sits on it.*

### Current problems (verified)

- `save()` re-encodes the **entire library to one JSON file on nearly every mutation** — every pin, archive, keystroke-adjacent edit. Each `LightbulbItem` now carries `meaningVector: [Double]` (hundreds of Float64s) inline, so the archive is dominated by vector data that JSON-encodes slowly and bloats every write.
- There are **zero tests**. The store is ~2,500 lines with 130+ functions of assignment policy, merge, dedupe, normalization, and scoring logic — exactly the code that silently regresses.
- One corrupted write = total data loss. Writes are atomic (good) but there is no backup generation, no recovery path.

### Goals

1. **Split vectors out of the main archive.** Store meaning vectors in a sidecar binary file (e.g. a flat `[UUID: [Float]]` blob or one file per model revision) keyed by item ID, loaded lazily. The main JSON archive shrinks to actual content. Migrate transparently: on first load, strip inline vectors into the sidecar; keep `decodeIfPresent` tolerance so old archives still open. Convert to `Float` — `Double` precision is wasted on embeddings.
2. **Debounce and background the saves.** Coalesce mutations (e.g. 500ms debounce with an immediate flush on `scenePhase` background/inactive and before any handoff to extensions). Encoding must leave the main actor; the `@Observable` store stays main-actor, the serialization does not.
3. **Snapshot rotation.** Keep the last 3–5 archive generations locally (rotate on successful save, e.g. daily granularity). On a failed decode at launch, fall back to the newest snapshot that decodes, and tell the user honestly what happened.
4. **Create a unit test target** (`LightbulbTests`) and cover the pure logic that V2 made load-bearing: `TagNormalizer`, circuit assignment tiers (high auto-files / medium suggests / low stays in Inbox; locked and dismissed always respected), circuit merge/dedupe id-remapping, search scoring order for a few canonical queries, archive round-trip including legacy JSON without vectors, and the snapshot-recovery path. Fast, deterministic, no simulator UI tests required.
5. **A shared read-only snapshot for extensions.** Widgets (Workstream 3) and intents (Workstream 4) need cheap access to "top timely bulbs, today's resurfaced bulb, pinned lists" without decoding the whole archive. On save, also write a small `WidgetSnapshot` JSON (a few KB, no vectors) into the app group container.

### Done when

- With 5,000 synthetic items (`generateSyntheticLibrary`), a pin toggle causes no perceptible UI hitch and the main archive file contains no vector arrays.
- `xcodebuild test` runs green and covers the behaviors above.
- Deleting a byte from the archive file then launching recovers from a snapshot with data intact.

---

## Workstream 2 — Sync and the data escape hatch

*Blindspot: the user runs Lightbulb on an iPhone **and** an iPad, and the two libraries never meet. And there is no way to get data out — no export of any kind. For a tool holding years of ideas, "trust us, it's on your phone" is not enough.*

### Goals

1. **iCloud sync between the user's devices.** Evaluate `CKSyncEngine` (CloudKit private database — designed for exactly this shape: local-first store, per-record sync, system account, no server code) against the iOS 27 SDK before committing; fall back to an iCloud Drive document + merge approach only if CKSyncEngine is unavailable or unsuitable. Sync items, circuits, tags, and memberships as records; sync attachments as `CKAsset`s. Vectors do **not** sync — they are derived data; each device regenerates them locally (this also sidesteps embedding-model-revision skew between devices).
2. **Conflict policy: never lose user words.** Field-level latest-wins for generated/AI fields; for user fields (`rawText`, `userNotes`, `userTitle`) prefer union/latest-edit and, if two devices edited the same user field divergently, keep both (append the loser under a visible "Conflicted copy" note) rather than silently dropping one. Locked memberships and dismissals merge as unions (a dismissal on either device holds).
3. **Offline-first always.** The app must be fully functional with no iCloud account and no network; sync is an enhancement layered on the local store, with a quiet status line in Settings (last synced, account state), not a gate.
4. **Export.** Settings gains "Export Library": (a) complete JSON archive + attachments as a zip for backup/re-import, and (b) human-readable Markdown — one file per circuit plus an Inbox file, with raw text, notes, dates, and links. Export via share sheet / Files. Import accepts the JSON zip and merges by ID (the store already has merge machinery for incoming captures — extend, don't duplicate).
5. Per-bulb/per-circuit **share-out**: a context action to copy or share any bulb (and a circuit's contents) as clean text/Markdown.

### Constraints

- CloudKit entitlements will require the paid developer account/team signing already used for device builds; keep all sync code compiled but inert when the entitlement or account is missing.
- Never push a schema the other device can't read: version the record schema and refuse-and-report rather than corrupt on unknown future versions.

### Done when

- A bulb captured on the iPhone simulator appears on the iPad simulator (or the mechanism is verified to the extent simulators allow, with device steps added to the README checklist).
- Export → wipe app → import restores the library including attachments, pins, locks, and dismissals.

---

## Workstream 3 — Widgets and capture surfaces (explicitly requested — make the widget *nice*)

*Carried from V2 workstream 6, now a first-class deliverable. The Home Screen is the app's chance to resurface thoughts without being opened — which is the entire product thesis.*

### Goals

1. **Widget extension target** reading the `WidgetSnapshot` from Workstream 1 (app group is already configured: `group.com.cajcodes.lightbulb`).
2. **"Today's Spark" widget (small + medium).** The hero. Shows one resurfaced bulb: title, a line of its content, and the *reason* line ("Similar to what you saved Tuesday") — the reason is what makes it feel intelligent rather than random. Small size: bulb + a capture button. Medium: bulb + reason + capture button + timely count ("2 timely"). Rotates on the daily deterministic seed the Inbox already uses, so widget and app agree. Tapping the bulb deep-links to its detail (extend the existing `lightbulb://` URL scheme with `lightbulb://bulb/<uuid>`); tapping capture opens the composer directly.
3. **Interactive list widget (medium/large).** Pick a pinned list circuit (Groceries); check items off from the Home Screen via an interactive `AppIntent` button per row — this must reuse `store.complete(_:)` semantics through a shared intent, not a parallel code path. This is the single most habit-forming widget for a grocery-list user.
4. **Lock Screen accessories.** Circular: capture glyph → composer. Rectangular: top timely bulb title.
5. **Control Center control and Action Button.** Both route to the capture composer via the existing App Intent; verify the iOS 27 `ControlWidget` API surface in the SDK.
6. **Voice capture** (carried from V2): a mic button in the composer; on-device transcription (check the iOS 27 SDK for the current Speech APIs — `SpeechAnalyzer`/`SpeechTranscriber` or `SFSpeechRecognizer` — and pick what's actually available); save the audio as the existing unused `AttachmentKind.voice` attachment with the transcript as raw text so enrichment runs on it. If simulator support for speech is limited, gate gracefully and document it.

### Design bar for the widgets

Warm and quiet, matching the app's material-card language: no data-dense dashboards, generous type, the circuit's color as an accent, sensible placeholder/redacted states, and a real empty state ("Nothing resurfaced today — capture something"). Support light/dark and tinted/Liquid Glass rendering modes so it doesn't look broken on styled Home Screens. Timeline refresh: daily for Today's Spark plus reload on `WidgetCenter` pokes after saves that change the snapshot — don't burn the refresh budget.

### Done when

- All widget sizes render correct data from a cold snapshot without launching the app, checking a grocery item off the widget updates the app, and every tap lands on the right screen.

---

## Workstream 4 — Be findable and scriptable: Spotlight, Siri, Shortcuts

*Blindspot: iOS already has a universal search box and an automation system, and Lightbulb is invisible to both. Capture has system surfaces; retrieval has none.*

### Goals

1. **Core Spotlight indexing.** Index every active bulb (`CSSearchableItem`: title, summary, raw text excerpt, circuit names as keywords; thumbnail for image attachments). Update the index incrementally on save; remove on archive (or mark archived — decide and be consistent), and purge on permanent delete. Tapping a Spotlight result deep-links to the bulb via the URL scheme from Workstream 3. Rebuild-index fallback in Settings.
2. **Query intents.** Extend App Intents beyond capture: "Search Lightbulb for <query>" returning matching bulbs (title + snippet) usable in Shortcuts and Siri, "Open circuit <name>", and "What's timely?" returning the Timely section. Expose bulbs/circuits as `AppEntity` with proper display representations so they compose in the Shortcuts app.
3. Keep the intents thin: they call into the same store/search code the app uses (share the ranked `searchResults`), launched in-process or via the app — no second search engine.

### Constraints

- Spotlight content is user-private but leaves the app's sandbox into the system index; add a Settings toggle ("Show bulbs in system Search", default on) that also clears the index when turned off.

### Done when

- A phrase from a week-old capture typed into system Spotlight surfaces the bulb, and a Shortcut can fetch today's timely bulbs without opening the app.

---

## Workstream 5 — Proactive surfacing: notifications that respect you

*Blindspot: `timeSensitivity` triggers an Inbox section, but if you never open the app, "book the ferry next week" dies silently. The organize-invisibly promise implies the app should occasionally speak first — with extreme restraint.*

### Goals

1. **Timely nudges.** When enrichment marks a bulb `now`, or `soon` crosses its ~2-day aging threshold, schedule a *single* local notification for a civilized hour ("You wanted to remember: Book the ferry"). Deep-link to the bulb. Never repeat for the same bulb; archiving/completing cancels pending ones.
2. **Optional daily digest.** One notification, default off, at a user-chosen time: "3 timely, 1 resurfaced spark today." Nothing if there's nothing.
3. **A hard budget.** At most one nudge + one digest per day, ever, enforced in code — batch overflow into the digest. An app for private thoughts that spams becomes an app that gets deleted.
4. **Privacy defaults.** Notification previews can contain personal thoughts; use a sensible title with content hidden until unlocked (respect the system preview setting), and offer "notify without content" in Settings.
5. Permission is requested **in context** (the first time a timely bulb exists, with an explanation), never at first launch.

### Done when

- A "remind me to… tomorrow" capture produces exactly one well-timed notification that opens the right bulb, and a week of heavy usage never produces more than the budget allows.

---

## Workstream 6 — Capture intelligence and delight

*Blindspots in what happens in the two seconds after save.*

### Goals

1. **Link metadata.** Saved URLs currently display as a bare host. At capture time, fetch title/icon/hero image with `LPMetadataProvider` (LinkPresentation), cache results locally on the item, and feed the fetched title into enrichment. This is a user-initiated fetch of a user-provided URL — consistent with local-first; do it opportunistically, time-boxed, and degrade to today's behavior offline. Never block the save on it.
2. **Echo detection.** Use the existing meaning vectors: after enrichment, if a new bulb is very close to an earlier one, quietly link them and show a small, dismissible line in detail and the post-capture toast: "You've sparked this before — March 12." Recurring thoughts are signal (that idea matters); frame it as recognition, never as a duplicate-scolding. Threshold conservatively; wrong "you've thought this before" claims are worse than missed ones.
3. **Capture feel.** A satisfying save: subtle haptic (`.success` feedback) + a brief glow/toast confirming where the bulb went ("Saved — filed to Groceries" / "Saved to Inbox"), which doubles as the transparency layer for invisible auto-filing and gives one-tap access to undo the filing. This closes the trust loop on Workstream 2 of V2.
4. **Screenshot awareness.** Shared/imported images that are screenshots should set `AttachmentKind.screenshot` (PNG of device-screen dimensions, or Photos metadata where available) so enrichment can treat them as "reference to something seen" rather than a photo.

### Done when

- Pasting a URL produces a rich card within a couple of seconds; capturing a re-occurring idea surfaces the earlier bulb; every save has tactile confirmation that names its destination.

---

## Workstream 7 — Library hygiene: the two-minute review

*Blindspot: entropy. Invisible organization still accumulates an Inbox of unfiled, aging bulbs, and nothing ever prompts a decision. Graveyards form silently.*

### Goals

1. **A lightweight review session**, reachable from the Inbox when (and only when) there's meaningful backlog (e.g. 10+ unfiled bulbs older than two weeks). One card at a time, big gestures: **Keep** (stays, resets its staleness clock), **File** (accept a suggested circuit — reuse the medium-tier suggestion UI), **Archive**. Hard cap per session (~10 cards) so it always feels finishable; show "done, see you next week" rather than an infinite queue.
2. The session order should be smart: bulbs with pending suggestions first (one tap resolves them), then oldest unfiled.
3. No guilt mechanics: no badges, no streaks, no red numbers. The entry point is an invitation ("2-minute tidy?"), and ignoring it forever must cost the user nothing.

### Done when

- After seeding a messy synthetic library, a review session resolves ten bulbs in under a minute of tapping, and the entry point disappears when the backlog is healthy.

---

## Workstream 8 — Trust, first-run, and inclusivity

### Goals

1. **App lock.** Optional Face ID/Touch ID (LocalAuthentication) gate on launch and on returning from background after a grace period. Private thoughts deserve a lock; keep it off by default and instant to unlock. The share extension keeps working while locked (capture in, no reading out).
2. **First-run onboarding.** Three quiet cards max: capture-first philosophy, "add the widget + share sheet" (the two surfaces users never discover alone), and "everything stays on your devices." Skippable, never shown again. The current first-run is an empty list with no guidance.
3. **Non-English graceful degradation.** `NLEmbedding.sentenceEmbedding(for: .english)` is hard-coded and `TagNormalizer`'s singularization is English-only. Detect the capture's dominant language (`NLLanguageRecognizer`); use the matching sentence embedding when Apple provides one, and when it doesn't, skip vectors for that bulb honestly (empty vector, keyword paths still work) instead of embedding non-English text with the English model and polluting similarity scores.
4. **Accessibility audit of V2 surfaces.** The new circuits detail, inbox sections, review mode, and widgets need VoiceOver labels (especially reason lines and confirm/reject buttons), Dynamic Type without truncation at accessibility sizes, and reduced-motion variants of any new animations.

---

## Global constraints (in addition to V2's)

- **New targets discipline.** Widget/intent extensions share code via a small internal framework or shared file membership — do not copy model files into targets (drift guaranteed). Keep extension memory small: read snapshots, never the full archive.
- **Deep links are now API.** Once `lightbulb://bulb/<uuid>` ships in widgets/Spotlight/notifications, it must keep working; route unknown IDs to a graceful "not found" state, not a crash.
- **Every proactive surface has an off switch.** Notifications, Spotlight, sync, echo notes — individually toggleable in Settings, honest defaults.
- **Verify against the installed iOS 27 SDK** for every system API named here (CKSyncEngine, ControlWidget, Speech, LinkPresentation, WidgetKit interactivity). Where the beta disagrees with this brief, implement the closest supported thing and document the gap in README's Current Beta Notes.
- Update the README "Device Checklist" for every behavior you add; several V3 features (widgets, notifications, Face ID, sync) need physical-device verification steps written down even though you can't run them.

## Suggested order

1. **Workstream 1** (foundations) — everything else reads from it.
2. **Workstream 3** (widgets + capture surfaces) — the explicitly requested deliverable; needs only the snapshot from 1.
3. **Workstream 2** (sync + export) — biggest trust unlock; independent of 3.
4. **Workstream 4** (Spotlight + intents), then **5** (notifications) — both ride on deep links from 3.
5. **Workstream 6** (capture delight), **7** (review), **8** (trust/polish) — in that order, as capacity allows.

Commit per workstream. If usage limits force a partial pass, land 1 + 3 completely rather than everything half-done: a solid foundation and a genuinely nice widget beat six stubs.
