# Lightbulb Feature Objectives

## Goal

Build a real first version of Lightbulb: fast capture first, local-first storage, circuits as destinations, facets as evidence, honest Apple-native enrichment, useful search, reversible archive, and an adaptive iPad circuits view.

## Feature Objectives

### Capture

Done means the user can save text, a pasted link, photos, direct camera captures, and files without choosing a folder. Raw content must be written before enrichment begins.

### Attachments And OCR

Done means image/file attachments are copied into the app's local storage, image text is extracted where Vision can read it, and that extracted text is searchable.

### Enrichment

Done means Lightbulb attempts the Apple Foundation Models path when available, clearly reports when it is unavailable, and falls back to local title, summary, behavior profile, facets, circuit suggestions, and relationship suggestions. Enrichment should describe what the bulb is for, and should never override locked user circuit choices.

### Search

Done means the app can find captures through keywords, OCR text, links, circuits, facets, archived markers, and a local "rough memory" search that tolerates imperfect wording. The keyboard must never trap the user away from the bottom tabs.

### Circuits

Done means circuits are first-class destinations with persistent name, color, symbol, kind, usage, and memberships. Membership records keep source, confidence, and lock state so model suggestions and user placements are distinguishable.

### Facets

Done means entities and topics remain available as advanced metadata under Settings. They can be renamed or merged, deleted from lightbulbs without deleting the lightbulbs, and intentionally promoted into circuits.

### List Circuits And Archive

Done means list circuits show a clean checklist and do not show connection decoration. Checking an item marks the Lightbulb complete, archives it from active views, and leaves it findable through Search.

### Review And Editing

Done means the user can open a capture, see raw content and AI metadata separately, edit user-visible fields, place/remove the bulb from circuits, archive it, restore it, or permanently delete it from the archive path.

### Notes And Relationships

Done means the detail view keeps additional notes prominent, re-enriches after note edits, and lets the user search for another Lightbulb to relate manually.

### Persistence

Done means captures, attachments, edits, enrichment state, circuit memberships, archive state, relationship dismissals, and relationships survive app relaunch.

### iPad Circuits View

Done means the iPad layout is not a stretched phone screen. It should have a circuit/sidebar feel, readable circuit traces, clean list-circuit behavior, and selected-bulb detail that keeps Around This Bulb available.

### System Surfaces

Done means the app exposes working system capture paths outside the main UI. This build includes a Share Sheet extension, an App Intent, and a `lightbulb://capture?text=...` URL route. Share Sheet captures should write a small incoming packet and appear when the main app drains the queue.

### Pinned Retrieval

Done means the user can swipe to pin from the Inbox, then see pinned Lightbulbs in the Active feed above resurfaced and recent items.

### Next System Surfaces

Done means a later pass adds one-tap voice capture, widgets, Control Center controls, and a dedicated Action Button route where the iOS 27 beta SDK supports them.

### Visual Direction

Done means the app has a warm, native, non-generic look, uses standard SwiftUI controls so iOS 27 Liquid Glass can appear naturally, includes a clean app icon, and uses at least one polished visual asset in context.

### Accessibility And Platform Fit

Done means Dynamic Type, VoiceOver basics, reduced motion, light/dark mode, safe areas, one-handed iPhone use, and iPad keyboard/resize friendliness are considered in the shipped screens.
