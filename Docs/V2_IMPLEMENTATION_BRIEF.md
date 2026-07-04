# Lightbulb V2 Implementation Brief

You are working on **Lightbulb**, a local-first iOS/iPadOS app for capturing stray thoughts with zero friction, organizing them invisibly with on-device AI, and surfacing them in helpful ways. Capture works well and must not be destabilized. Your job is to make the *organize* and *surface* halves of the promise real.

Read `README.md` and `Docs/FEATURE_OBJECTIVES.md` first. Build with:

```zsh
DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer xcodebuild \
  -project Lightbulb.xcodeproj -scheme Lightbulb \
  -destination 'platform=iOS Simulator,name=iPhone 15 Pro Max,OS=27.0' build
```

## Product vision (the bar for every decision)

> "An app that captures my random thoughts with no friction, then organizes them invisibly and surfaces them in helpful ways."

Three consequences:

1. **Capture is sacred.** Raw text is saved before anything else happens, and nothing the AI does may ever alter, hide, or lose it. This already works; don't regress it.
2. **Organization is invisible.** The user should never *have* to file anything. But invisible means *quiet and trustworthy*, not *aggressive*. A wrong auto-filing is worse than no filing — it erodes trust in the whole system. Precision over recall, everywhere.
3. **Surfacing is the payoff.** A capture tool that only stores things is a graveyard. The app must bring the right bulb back at the right moment, and always be able to say *why* it resurfaced something.

## Code map

| Area | File |
|---|---|
| Data models (items, circuits, tags, memberships) | `Lightbulb/Models/LightbulbModels.swift` |
| Store: persistence, circuit assignment, relationships, search scoring | `Lightbulb/Services/LightbulbStore.swift` |
| AI enrichment (Foundation Models + local fallback) | `Lightbulb/Services/EnrichmentService.swift` |
| Inbox / Active feed | `Lightbulb/Features/Home/InboxView.swift` |
| Search | `Lightbulb/Features/Search/SearchView.swift` |
| Circuits view ("circuit board" UI) | `Lightbulb/Features/Graph/RelationshipGraphView.swift` |
| Detail view | `Lightbulb/Features/Detail/LightbulbDetailView.swift` |
| Capture composer | `Lightbulb/Features/Capture/CaptureComposerView.swift` |
| Root navigation / tabs | `Lightbulb/Features/App/AppRootView.swift` |
| Share extension | `LightbulbShareExtension/ShareViewController.swift` |

Useful existing affordances: `LightbulbStore.generateSyntheticLibrary(count:)` seeds up to 10k items for scale testing. `CircuitMembership` already records `source`, `confidence`, and `isLocked` — the provenance model is good; the logic feeding it is what needs work.

---

## Workstream 1 — Make enrichment genuinely smart (highest priority)

### Current problems (verified in code)

- **Brittle model I/O.** `EnrichmentService.enrich` asks the Foundation Model for a line-formatted response ("Title: …", "Tags: …") and parses it with string splitting (`parseModelResponse`). Any format drift silently degrades to fallback values. The FoundationModels framework supports **guided generation** (`@Generable` structs with `@Guide` annotations passed to `session.respond(to:generating:)`). Use it — this alone will make enrichment far more reliable. Verify the exact API surface against the iOS 27 SDK in Xcode; don't trust memory or blogs.
- **Hard-coded personal shims in the fallback.** `inferCircuitNames` special-cases "Black Harbour", "milk", "eggs", "Lightbulb research". `inferTopics` has a fixed personal topic taxonomy ("Business Development", "Apple Intelligence"…). These were dev scaffolding. Replace with general-purpose logic that derives candidates from the user's *actual existing circuits and facets* plus NL signals — never from a hard-coded list of the developer's projects.
- **Fabricated confidence.** The fallback assigns `confidence: 0.76` if any circuit name was guessed, `0.52` otherwise. Downstream thresholds (e.g. `applyCircuitSuggestions` requires `>= 0.62`) then make decisions on invented numbers. Make confidence mean something: base it on the strength of the evidence (exact name match of an existing circuit > facet overlap > keyword guess), and document the scale in a comment where it's defined.
- **No semantic layer.** "Meaning" matching (`matchesMeaning`), relationship suggestions, and search all reduce to lemma-keyword overlap. Add on-device sentence embeddings (the `NaturalLanguage` framework provides `NLContextualEmbedding` / `NLEmbedding` — verify availability in the iOS 27 SDK). Compute and persist one vector per bulb at enrichment time (schema-version the storage; older items get vectors lazily). Use cosine similarity as an additional signal for: search ranking, relationship suggestions, and circuit assignment (compare a new bulb against a centroid of each circuit's members).

### Goals

1. Replace line-format prompting with guided generation; keep a single well-structured `EnrichmentDraft` as the boundary type so the fallback path is unchanged in shape.
2. Strip all developer-personal vocabulary from the fallback; the fallback must work for a stranger's data.
3. Add persisted embeddings and wire them into search, relationships, and circuit assignment as a *scoring signal*, not a sole decider.
4. Keep enrichment fully local. If both Foundation Models and embeddings are unavailable, the current deterministic path must still produce something sane.

### Constraints

- Never override a membership where `isLocked == true`, and never re-add a circuit in `dismissedCircuitIDs`. (The store already respects this — preserve it through any refactor.)
- Enrichment at bootstrap currently runs serially per pending item (`bootstrap()` in the store). Don't let a big backlog block the UI; process in the background with the newest items first.
- Re-enrichment after note edits must keep working (`updateNotes` → `enrich`).

### Done when

- A capture like "that podcast idea about lighthouse keepers — could be an episode for the maritime series" gets a correct title, kind=idea, intent=create, and lands in an existing relevant circuit *if one exists*, without any keyword from a hard-coded list being involved.
- Malformed model output can no longer produce a half-parsed item (guided generation or full fallback, nothing in between).
- Search for a paraphrase ("that thing about the lonely lighthouse guy") finds the bulb via embedding similarity even with zero keyword overlap.

---

## Workstream 2 — Circuit assignment discipline (make "invisible" trustworthy)

### Current problems

- `matchingExistingCircuits` (LightbulbStore) adds a bulb to any circuit whose **name appears as a substring anywhere in the bulb's searchable text**. A circuit named "Shop" swallows every bulb containing the word "shop". This runs inside `reconcileCircuitsWithItems`, which runs on nearly every mutation, so pollution compounds over time.
- `reconcileCircuitsWithItems` also backfills memberships for *empty-membership* bulbs from topic/tag guesses, creating circuits nobody asked for.
- Every auto-membership is applied silently and immediately — there is no confidence tier where the app *suggests* instead of *acts*.

### Goals

1. Centralize all circuit-assignment decisions in one place (a small `CircuitAssignmentPolicy` or similar) so there is exactly one code path that can add a non-user membership. Today it's spread across `applyCircuitSuggestions`, `reconcileCircuitsWithItems`, and `matchingExistingCircuits`.
2. Introduce **three confidence tiers**:
   - **High** (exact/alias circuit-name match, list-item signals for list circuits, embedding similarity strongly above the circuit centroid): auto-file silently. This is the "invisible" case.
   - **Medium**: create the membership as a visible *suggestion* (a new membership state, or reuse `source == .modelSuggestion` + a `needsConfirmation` flag — pick whichever migrates cleanly). Surface it in the detail view and circuit view with one-tap confirm/reject. Rejecting must record the dismissal so it never comes back.
   - **Low**: do nothing. The bulb stays in Inbox. Inbox is an honest state, not a failure.
3. Word-boundary or token-level matching instead of raw substring matching for circuit names; require corroborating evidence (facet overlap or embedding similarity) for short/generic circuit names (< 5 chars or dictionary words).
4. Reconciliation must be **idempotent and conservative**: re-running it on unchanged data must not add or remove memberships.

### Done when

- Seeding with `generateSyntheticLibrary` then adding a bulb "stopped by the coffee shop, thought about the app's onboarding" does NOT join a "Shop" circuit.
- A grocery item still auto-files to Groceries instantly (list signals are high-confidence).
- The user can see, in the detail view, which circuits were auto-assigned vs. suggested vs. placed by them (labels already exist via `CircuitMembershipSource.label`).

---

## Workstream 3 — Circuits view that's actually useful

### Current problems

The circuits tab (`RelationshipGraphView.swift`) renders a decorative "circuit board" — vertical color traces per circuit next to each card, junction badges, an inline "Around This Bulb" expander. It looks conceptual but fails at the two jobs a collections view has: **orient** (what's in here? what changed?) and **act** (add, move, complete, rename). Additional concrete failures:

- Only 7 circuits (12 on iPad) are shown (`maxCircuits`), with no way to reach the rest.
- No circuit management in place — rename/merge/pin live in Settings facets or nowhere.
- The traces column consumes ~80pt of every row to convey membership that a small colored chip already conveys.

### Goals

1. **Rebuild the tab as a circuit list → circuit detail flow.** The tab root shows all circuits (searchable, no cap): pinned first, then by recent activity; each row shows name, color/symbol, item count, and a one-line "recent" hint (most recent bulb title or "3 new this week"). Keep an "Inbox / Unfiled" pseudo-row so unfiled bulbs are reachable here too.
2. **Circuit detail screen** is the working surface:
   - Header: name, kind, count, context menu with Rename / Pin / Change kind / Merge into… / Archive circuit.
   - **Suggested** section (medium-tier memberships from Workstream 2) with one-tap confirm/reject, only when suggestions exist.
   - Members list: pinned first, then recent. List circuits keep the existing clean checklist behavior exactly as-is (it works).
   - A capture button that creates a new bulb **pre-placed in this circuit** with `source: .capturedInCircuit, isLocked: true` — capture-in-context is the cheapest way to make circuits feel alive.
3. **An on-device circuit digest** at the top of idea-circuit detail: 1–2 sentences generated by the Foundation Model summarizing what's accumulating ("Mostly character notes and setting research; 4 new this week"). Cache it; regenerate only when membership changes. Fall back to a deterministic count-based sentence when the model is unavailable.
4. Keep "Around This Bulb" relationships, but move them to the bulb detail view (they partly live there already) rather than inline expanders in the list.
5. Delete the traces/junction decoration. Replace with compact colored chips (component exists in `CircuitBulbCard`'s `FlowLayout` labels).

### Constraints

- Don't break iPad: the regular-width layout keeps a sidebar (circuit list) + detail split, which maps naturally onto the new structure.
- `store.focusedCircuitID` deep-links from Search and detail must keep working.
- Preserve accessibility identifiers used by the verified simulator flows where feasible (`circuit-chip-*`, `circuit-bulb-*`) or update the README checklist accordingly.

### Done when

- Every circuit is reachable, renameable, mergeable, and pinnable from the Circuits tab itself.
- Opening the Groceries circuit and opening an idea circuit feel like two purpose-built screens (checklist vs. digest+members).
- You can capture directly into a circuit in two taps from its detail screen.

---

## Workstream 4 — Surfacing: give the Inbox a reason to be opened

### Current problems

`activeFeedItems()` blends pinned + recent + circuit-active + relationship-scored items into one undifferentiated "Active" list. The user can't tell why anything is there. `timeSensitivity` ("now"/"soon"/"someday") is captured and then never used. Nothing ever resurfaces with an explanation.

### Goals

1. Restructure the Inbox into intentional sections (top to bottom):
   - **Pinned** (exists, keep).
   - **Needs a decision** — bulbs with pending circuit *suggestions* (Workstream 2 medium tier) and failed enrichments. One-tap actions inline. Hidden when empty; this section must never nag.
   - **Timely** — bulbs whose `timeSensitivity` is `now`, or `soon` and older than ~2 days. This is the first real use of that field.
   - **Recent** — reverse-chronological captures (the honest default).
   - **Resurfaced** — 1–3 older bulbs picked by a daily-rotating heuristic (embedding-nearness to this week's captures, or accepted relationships to recently touched bulbs, or "captured around this date"). **Every resurfaced card shows a one-line reason** ("Related to 'onboarding flow' from Tuesday", "Saved 3 months ago, similar to what you're writing now"). Deterministic per day (seed by date) so the list doesn't reshuffle on every visit.
2. Add a swipe/context action "Not relevant" on resurfaced cards that suppresses that bulb from resurfacing for a long period. Persist it.
3. Keep everything findable: sections filter, never hide — a bulb absent from the feed is still in Search and its circuit.

### Done when

- Opening the app after a few days shows a small, comprehensible feed with visible reasons, not a wall of 48 mixed cards.
- A bulb captured with "remember to book the ferry next week" appears under Timely within a couple of days, without the user tagging anything.

---

## Workstream 5 — Search UI polish

Search ranking (`searchScore` in the store) is decent; the UI is a bare text field and a flat list. Goals:

1. **Scope chips** under the field: All / Bulbs / Lists / Links / Attachments / Archived. Implement as filters over the existing ranked results — don't build a second search pipeline.
2. **Match context in results**: each result row shows a snippet of *where* the match occurred (title, note text, OCR text, circuit name), with the matched term(s) bolded. When the match came only from meaning/embedding similarity, label it softly ("similar idea") so fuzzy results don't look like errors.
3. **Group circuit hits**: when the query matches circuit names, show a compact "Circuits" row group at top that deep-links into circuit detail (`onOpenCircuit` already exists).
4. **Recent searches** (last ~5, persisted, tappable) in the empty state, above the existing Active Circuits chips.
5. Preserve the keyboard-dismissal behaviors (Done button, drag, outside tap) — these were deliberate fixes for an iOS 27 beta issue; the `.lightbulbTextInputSafety()` modifier stays on all text inputs.

Done when a search for a half-remembered phrase shows *why* each result matched, and archived/completed items are visually distinct (they already carry markers — make sure the compact card shows them).

---

## Workstream 6 (stretch, only after 1–5 build clean) — Capture surface expansion

The README's "Not In This Pass Yet" list is the roadmap: one-tap **voice capture** in the composer (on-device speech transcription; check the iOS 27 SDK for the current Speech APIs before choosing one), a **Home Screen widget** with a quick-capture button + one resurfaced bulb, **Control Center** control, and an **Action Button** route via the existing App Intent. Voice capture is the highest-value item: transcribe locally, save raw audio as a `voice` attachment (the `AttachmentKind.voice` case already exists and is unused), and let enrichment run on the transcript. Each of these must degrade gracefully in the simulator.

---

## Global constraints (apply to everything)

- **Local-first, no network.** No cloud calls, no accounts, no telemetry. Private Cloud Compute is explicitly not depended on.
- **Never lose or mutate raw user input.** `rawText`, `userNotes`, `userTitle`, and attachments are user property; AI writes only to generated fields.
- **User choices are law.** Locked memberships, dismissed circuits, and dismissed relationships must survive every reconcile/re-enrich/migration path.
- **Data migration.** `LightbulbArchive` has a `schemaVersion` and tolerant decoding (`decodeIfPresent` everywhere). Follow that pattern for any new persisted field; existing users' JSON must load.
- **iOS 27 beta quirks** (documented in README): Writing Tools stays disabled on text inputs; launch screen key and four-orientation iPad declarations stay; Foundation Models may be unavailable in the simulator, so every model-powered feature needs a visible-but-calm fallback (the `AIStatusView` pattern).
- **Scale.** After changes, run `generateSyntheticLibrary(count: 5000)` and confirm the Inbox, Circuits, and Search remain responsive. Note that `rebuildRelationships` runs on most mutations — if you touch it, keep the candidate-index pruning and don't make it more frequent.
- **Verification.** Build for both iPhone 15 Pro Max and iPad mini A17 Pro simulators. Re-run the README "Device Checklist" flows you affected and update README/checklist text where behavior intentionally changed.
- **Style.** Match existing code: SwiftUI + `@Observable` store, plain structs, no new dependencies, no SwiftData migration, warm native visual language with `.regularMaterial` cards.

## Suggested order

1. Workstream 2 (assignment discipline) — small, unblocks trust.
2. Workstream 1 (guided generation + embeddings) — the engine.
3. Workstream 3 (circuits UI) — the biggest visible payoff.
4. Workstream 4 (inbox surfacing) — depends on 1 & 2's signals.
5. Workstream 5 (search UI).
6. Workstream 6 only if everything above is verified.

Commit per workstream with clear messages. If an SDK capability you need (guided generation, contextual embeddings, speech APIs) turns out to be unavailable or different in the iOS 27 beta, implement the deterministic fallback version of the feature, note the gap in the README's Current Beta Notes, and move on — do not stub out fake AI behavior.
