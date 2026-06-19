# Lightbulb Feature Objectives

## Goal

Build a small but real first version of Lightbulb: fast capture first, local-first storage, honest Apple-native enrichment, useful search, and an adaptive iPad relationship view.

## Feature Objectives

### Capture

Done means the user can save text, a pasted link, photos, direct camera captures, and files without choosing a folder. Raw content must be written before enrichment begins.

### Attachments And OCR

Done means image/file attachments are copied into the app's local storage, image text is extracted where Vision can read it, and that extracted text is searchable.

### Enrichment

Done means Lightbulb attempts the Apple Foundation Models path when available, clearly reports when it is unavailable, and falls back to local title, summary, tags, topics, entities, and relationship suggestions. Enrichment should prefer existing tag names before creating new near-duplicates.

### Search

Done means the app can find captures through keywords, OCR text, links, tags, entities, and a local "rough memory" search that tolerates imperfect wording. The keyboard must never trap the user away from the bottom tabs.

### Tags

Done means entities and topics are browsable as first-class tag objects. Tags can be favorited, renamed or merged, deleted from lightbulbs without deleting the lightbulbs, and switched between Collection and List display modes.

### List Tags And Archive

Done means List-mode tags show a clean checklist. Checking an item marks the Lightbulb complete, archives it from active views, and leaves it findable through Search.

### Review And Editing

Done means the user can open a capture, see raw content and AI metadata separately, edit user-visible fields, and delete the item.

### Notes And Relationships

Done means the detail view keeps additional notes prominent, re-enriches after note edits, and lets the user search for another Lightbulb to relate manually.

### Persistence

Done means captures, attachments, edits, enrichment state, and relationships survive app relaunch.

### iPad Relationship View

Done means the iPad layout is not a stretched phone screen. It must show saved ideas spatially, use shared entities/topics/source/manual relationships to influence grouping and line strength, and keep previews available from graph nodes.

### System Surfaces

Done means the app exposes working system capture paths outside the main UI. This build includes a Share Sheet extension, an App Intent, and a `lightbulb://capture?text=...` URL route. Share Sheet captures should appear when the main app returns to the foreground.

### Pinned Retrieval

Done means the user can swipe to pin from the Inbox, then see pinned Lightbulbs in a horizontal row above the recent list.

### Next System Surfaces

Done means a later pass adds one-tap voice capture, widgets, Control Center controls, and a dedicated Action Button route where the iOS 27 beta SDK supports them.

### Visual Direction

Done means the app has a warm, native, non-generic look, uses standard SwiftUI controls so iOS 27 Liquid Glass can appear naturally, includes a clean app icon, and uses at least one polished visual asset in context.

### Accessibility And Platform Fit

Done means Dynamic Type, VoiceOver basics, reduced motion, light/dark mode, safe areas, one-handed iPhone use, and iPad keyboard/resize friendliness are considered in the shipped screens.
