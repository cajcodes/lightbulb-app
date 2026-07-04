# Lightbulb

Lightbulb is a native iPhone and iPad app for capturing stray thoughts, links, screenshots, voice notes, files, and unfinished ideas before they disappear. The current build is local-first: it saves raw captures immediately, enriches them afterward, and stays useful when Apple Intelligence is unavailable.

## Target

- Xcode 27 beta, build 27A5194q
- iOS/iPadOS 27 SDK
- Primary physical devices: iPhone 15 Pro Max on iOS 27 beta 2, iPad mini (A17 Pro) on iPadOS 27 beta 2
- Primary simulators used here: iPhone 15 Pro Max on iOS 27.0 and iPad mini (A17 Pro) on iPadOS 27.0

## What Works In This Build

- Fast text capture
- Optional pasted link capture
- Icon-only attachment controls for photo import, direct camera capture, and file import
- OCR for image attachments through Vision
- Raw capture preservation before enrichment
- Local persistence across relaunches
- Generated title, summary, behavior profile, facets, circuit suggestions, and relationship suggestions
- Structured Foundation Models enrichment with deterministic local fallback when Apple Intelligence is unavailable
- Persisted local meaning vectors for search, relationships, resurfacing, and conservative circuit assignment
- First-class Circuits view with persistent circuit color, symbol, kind, and membership source
- Circuit suggestions use a visible confirmation state when confidence is medium
- Entities and topics remain as facets under Settings for rename/merge cleanup and promotion into circuits
- List circuits use a clean checklist and skip relationship decoration
- Inbox separates pinned, decisions, timely captures, recent captures, and resurfaced older bulbs with reasons
- Search ranks by text, facets, circuits, attachments, and local meaning signals, including archived matches, scoped filters, circuit hits, and match context
- Archive lifecycle with swipe archive, undo, detail archive/restore, Settings archive browser, restore, and permanent delete
- Foundation Models availability check with visible local fallback
- Search keyboard dismissal through Done, drag/scroll, and outside-tap focus reset
- Detail view with raw content, notes, manual circuit placement, AI profile, attachments, edit, archive, and Around This Bulb
- Adaptive iPad layout with a circuit sidebar, circuit bulbs, and selected-bulb detail
- App Intent for adding text through Shortcuts/Siri surfaces where available
- Shortcuts/Siri intents for searching Lightbulb and asking what is timely
- Share Sheet extension for shared text, URLs, images, and files. The extension writes small incoming packets; the main app drains and enriches them on launch/foreground.
- Home Screen widgets for Today's Spark and pinned list circuits
- Lock Screen accessories for capture and timely resurfacing
- Control Center capture control through WidgetKit's control API
- Interactive pinned-list widget actions that are applied when the app refreshes from shared storage
- `lightbulb://capture?text=...`, `lightbulb://bulb/<id>`, and `lightbulb://circuit/<id>` URL routes
- Core Spotlight indexing with a Settings toggle
- Optional timely nudges, optional daily digest, and hidden-content notification mode
- Library backup export as a zip, human-readable Markdown export, and backup import/merge
- Per-bulb and per-circuit share-out as clean text/Markdown
- iCloud Drive mirror for the archive and attachments when the signed app has an iCloud container
- Local snapshot recovery and vector sidecar storage, so the main archive no longer carries embedding arrays
- First-run onboarding, optional Face ID/Touch ID app lock, and a two-minute Inbox tidy session
- Link previews, echo detection for recurring thoughts, screenshot-aware attachments, and voice-note recording
- Non-English captures avoid English-only meaning vectors when a matching embedding is unavailable
- Unit tests for persistence, search, normalization, merge behavior, and snapshot recovery
- iOS 27 launch screen key and app icon assets

## Current Beta Notes

- Foundation Models is present in the iOS 27 SDK, but Apple notes that simulator support can be limited. If the local model is unavailable, Lightbulb shows a fallback state and uses deterministic local enrichment.
- Private Cloud Compute may not work in simulators according to Apple's iOS/iPadOS 27 beta notes, so this app does not depend on it.
- iOS 27 beta 1 hit a UIKit proofreading crash while simulator automation typed into editable fields. The app disables Writing Tools on its capture/search/edit text inputs for now.
- iOS/iPadOS 27 apps built with the latest SDK must include a launch screen. This project includes `UILaunchScreen`.
- iPad apps built with the iOS 27 SDK should declare all four orientations for continuous resizing. This project does that.
- Xcode beta is installed at `/Applications/Xcode-beta.app`. The regular Xcode is currently selected globally, so command-line builds should use `DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer`.
- The Share Sheet extension uses the shared app group `group.com.cajcodes.lightbulb`. If a physical-device build asks for signing repair, enable App Groups for both the app and the Share Extension target in Xcode.
- The widget extension also uses `group.com.cajcodes.lightbulb`. Enable App Groups for the app, Share Extension, and Widget Extension when signing for devices.
- The iCloud mirror uses the `iCloud.com.cajcodes.lightbulb` document container. It stays quiet when iCloud is unavailable or the entitlement is not active.
- CKSyncEngine is present in the iOS 27 SDK, but this pass uses an iCloud Drive mirror plus merge policy instead of record-level CloudKit sync. That is easier to verify on beta devices and keeps the local archive readable.
- Voice capture records a local audio attachment. Live transcription is intentionally not wired into the save path yet because the iOS 27 speech APIs need a dedicated device pass.

## Verified In Simulator

- Built with Xcode 27 beta build 27A5194q.
- Launched on iPhone 15 Pro Max iOS 27.0 simulator.
- Created text captures, opened the Photos picker, opened the direct camera UI, opened the document picker, searched saved items, opened details, edited notes, manually related ideas, completed a list item, restored it from Archive, and confirmed persistence after relaunch.
- Confirmed the Share Extension target builds cleanly, is embedded inside the app, and declares activation support for text, URLs, images, and files.
- Confirmed the Widget Extension target builds cleanly, is embedded inside the app, and includes Today's Spark, pinned list widgets, Lock Screen accessories, and the Control Center capture control.
- Confirmed the LightbulbTests target runs green.
- Launched on iPad mini (A17 Pro) iPadOS 27.0 simulator.
- Checked the adaptive split layout, toolbar view switcher, and Circuits view. Circuit rows stay readable and list circuits show as checklists.
- Verified facet management lives under Settings and the Entities/Topics switcher works with generated topics.
- Verified the custom URL route adds captures after the iOS open confirmation.
- Verified groceries/shopping-list language creates or reuses a `Groceries` list circuit rather than making relationship noise.
- Physical-device testing is intentionally left for your iPhone 15 Pro Max and iPad mini (A17 Pro) after signing is selected locally in Xcode.

## Run It

```zsh
cd /Users/christopher/Local/lightbulb-app
DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer xcodebuild \
  -project Lightbulb.xcodeproj \
  -scheme Lightbulb \
  -destination 'platform=iOS Simulator,name=iPhone 15 Pro Max,OS=27.0' \
  build
```

Then open `Lightbulb.xcodeproj` in Xcode 27 beta and run the `Lightbulb` scheme on an iOS 27 simulator or your iOS 27 beta devices.

For physical devices, set your Apple development team in Signing & Capabilities first. The bundle identifier is `com.cajcodes.lightbulb`.

## Device Checklist

On the iPhone 15 Pro Max:

- Create a text capture.
- Create a text capture with a photo, a direct camera capture, and a file attachment.
- Paste a URL and save it.
- Record a short voice note and save it.
- Share a Safari page into Lightbulb and confirm it auto-saves after the countdown.
- Return to Lightbulb after sharing and confirm the Inbox updates without force quitting.
- Search for a word from the capture or attachment metadata.
- Search for a saved phrase in system Spotlight and confirm it opens the right bulb.
- Open Search, focus the field, then dismiss the keyboard with Done and by dragging the results.
- Open Circuits and confirm every circuit is reachable from the list, with Inbox / Unfiled available at the top.
- Confirm a clear high-confidence capture files automatically, while a less certain placement appears under Needs a decision with Confirm and Reject actions.
- Open a circuit, use Capture Here, save a bulb, and confirm it is placed in that circuit as a user choice.
- Rename a test circuit, pin/unpin it, change its kind, and open Merge into... from the circuit detail menu.
- Open Settings > Facets, switch between Entities and Topics, rename a test facet, favorite/unfavorite it, and promote one into a circuit.
- Use a grocery/list circuit and check one item. It should leave the active list but remain findable in Search as Completed.
- Edit the raw note and save.
- Add additional notes in the detail view and confirm enrichment updates.
- Manually add a lightbulb to a circuit from detail and remove it again; the user choice should stick.
- Use the relationship search field to relate one Lightbulb to another.
- Archive a test capture from Inbox/Search/detail, undo once, then archive again and restore it from Settings > Archive.
- Share a single bulb as text from its detail menu.
- Share a circuit from the circuit detail menu.
- Open Settings, export a Library Backup zip, then export Markdown and confirm both can be shared to Files.
- Import a backup zip into a fresh simulator/device install and confirm the library merges back in.
- Turn Spotlight off in Settings and confirm Lightbulb clears from system Search; turn it back on afterward.
- Turn on Timely Nudges only after a timely bulb exists, then confirm the permission prompt appears in context.
- Turn on Daily Digest, then turn on Hide Notification Content and confirm Settings keeps both choices.
- Turn on App Lock, background the app, return, and confirm Face ID/Touch ID unlocks it.
- Add Today's Spark and Lightbulb List widgets to the Home Screen. Pin a list circuit first so the list widget has something useful to show.
- Add the Lock Screen accessory and Control Center capture control.
- Check a pinned-list item from the widget, open Lightbulb, and confirm the item is completed.
- Capture one thought twice with similar wording and confirm the second detail view recognizes the earlier echo.
- Seed or create at least ten old unfiled bulbs, run the 2-minute tidy, and confirm the entry point disappears when the backlog is healthy.
- With the same signed build on both devices and iCloud enabled, create a bulb on the iPhone, open the iPad, and confirm the iCloud Drive mirror pulls it in.
- Force quit and relaunch to confirm persistence.
- Check the AI status panel for Foundation Models availability.

On the iPad mini (A17 Pro):

- Rotate and resize if using Stage Manager.
- Open the Circuits tab and confirm the sidebar plus detail layout stays readable.
- Confirm idea circuits show a short digest and members, while list circuits show the clean checklist.
- Confirm circuit suggestions appear in the circuit detail Suggested section when confidence is medium.
- Open a related item from Around This Bulb.
- Confirm the capture sheet and detail editor use the larger screen cleanly.
- Add and inspect the medium widgets on the iPad Home Screen.
- Confirm `lightbulb://circuit/<id>` links from widgets open the matching circuit.

## Not In This Pass Yet

- Live on-device transcription for voice notes
- Record-level CloudKit sync through CKSyncEngine
- A configurable widget picker for choosing exactly which pinned list appears
- Full App Entity support for opening named circuits directly from Shortcuts

## Documentation Sources Checked

- [iOS & iPadOS 27 Beta Release Notes](https://developer.apple.com/documentation/ios-ipados-release-notes/ios-ipados-27-release-notes)
- [Xcode 27 Beta Release Notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes)
- [Adopting Liquid Glass](https://developer.apple.com/documentation/TechnologyOverviews/adopting-liquid-glass)
- [UIDesignRequiresCompatibility](https://developer.apple.com/documentation/bundleresources/information-property-list/uidesignrequirescompatibility)
- [App Extension Keys](https://developer.apple.com/library/archive/documentation/General/Reference/InfoPlistKeyReference/Articles/AppExtensionKeys.html)
- [PhotosPicker](https://developer.apple.com/documentation/photosui/photospicker)
- [UIImagePickerController camera source](https://developer.apple.com/documentation/uikit/uiimagepickercontroller/sourcetype-swift.enum/camera)
- [NSCameraUsageDescription](https://developer.apple.com/documentation/bundleresources/information-property-list/nscamerausagedescription)
- WidgetKit widgets, interactive buttons, and control widgets from the installed iOS 27 SDK
- Core Spotlight indexing and Lightbulb deep links from the installed iOS 27 SDK
- LinkPresentation metadata fetching from the installed iOS 27 SDK
- UserNotifications and LocalAuthentication from the installed iOS 27 SDK
