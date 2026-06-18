# Lightbulb Feature Objectives

## Goal

Build a small but real first version of Lightbulb: fast capture first, local-first storage, honest Apple-native enrichment, useful search, and an adaptive iPad relationship view.

## Feature Objectives

### Capture

Done means the user can save text, a pasted link, and attachments without choosing a folder. Raw content must be written before enrichment begins.

### Attachments And OCR

Done means image/file attachments are copied into the app's local storage, image text is extracted where Vision can read it, and that extracted text is searchable.

### Enrichment

Done means Lightbulb attempts the Apple Foundation Models path when available, clearly reports when it is unavailable, and falls back to local title, summary, tags, topics, entities, and relationship suggestions.

### Search

Done means the app can find captures through keywords, OCR text, links, tags, entities, and a local "rough memory" search that tolerates imperfect wording.

### Review And Editing

Done means the user can open a capture, see raw content and AI metadata separately, edit user-visible fields, and delete the item.

### Persistence

Done means captures, attachments, edits, enrichment state, and relationships survive app relaunch.

### iPad Relationship View

Done means the iPad layout is not a stretched phone screen. It must show saved ideas spatially, with visible connection lines and relationship explanations.

### System Surfaces

Done means the app exposes at least one working system capture path outside the main UI. This build includes an App Intent and a `lightbulb://capture?text=...` URL route. A Share Sheet extension remains a next cut because it needs a second signed target.

### Visual Direction

Done means the app has a warm, native, non-generic look, uses standard SwiftUI controls so iOS 27 Liquid Glass can appear naturally, includes a clean app icon, and uses at least one polished visual asset in context.

### Accessibility And Platform Fit

Done means Dynamic Type, VoiceOver basics, reduced motion, light/dark mode, safe areas, one-handed iPhone use, and iPad keyboard/resize friendliness are considered in the shipped screens.
