# Lightbulb

Lightbulb is a native iPhone and iPad app for capturing stray thoughts, links, screenshots, files, and unfinished ideas before they disappear. The first build is local-first: it saves raw captures immediately, enriches them afterward, and stays useful when Apple Intelligence is unavailable.

## Target

- Xcode 27 beta, build 27A5194q
- iOS/iPadOS 27 SDK
- Primary physical devices: iPhone 15 Pro Max on iOS 27 beta 1, iPad mini A17 Pro on iPadOS 27 beta 1
- Primary simulator used here: iPhone 17 Pro Max on iOS 27.0, because this Xcode install does not include an iPhone 15 Pro Max iOS 27 simulator

## What Works In This Build

- Fast text capture
- Optional pasted link capture
- Icon-only attachment controls for photo import, direct camera capture, and file import
- OCR for image attachments through Vision
- Raw capture preservation before enrichment
- Local persistence across relaunches
- Generated title, summary, tags, entities, topics, and relationship suggestions
- First-class Tags tab with separate Entities and Topics views
- Tag favorites, rename/merge cleanup, delete-association action, and Collection/List display modes
- List-mode tags with check-to-complete behavior that archives lightbulbs without deleting them
- Foundation Models availability check with visible local fallback
- Keyword search and local meaning search fallback
- Search keyboard dismissal through Done, drag/scroll, and outside-tap focus reset
- Detail view with raw content, AI metadata, attachments, edit, and delete
- Adaptive iPad layout with a metadata-aware relationship graph/canvas
- App Intent for adding text through Shortcuts/Siri surfaces where available
- Share Sheet extension for shared text, URLs, images, and files, with foreground refresh when the main app returns
- `lightbulb://capture?text=...` URL capture route
- iOS 27 launch screen key and app icon assets

## Current Beta Notes

- Foundation Models is present in the iOS 27 SDK, but Apple notes that simulator support can be limited. If the local model is unavailable, Lightbulb shows a fallback state and uses deterministic local enrichment.
- Private Cloud Compute may not work in simulators according to Apple's iOS/iPadOS 27 beta notes, so this app does not depend on it.
- iOS 27 beta 1 hit a UIKit proofreading crash while simulator automation typed into editable fields. The app disables Writing Tools on its capture/search/edit text inputs for now.
- iOS/iPadOS 27 apps built with the latest SDK must include a launch screen. This project includes `UILaunchScreen`.
- iPad apps built with the iOS 27 SDK should declare all four orientations for continuous resizing. This project does that.
- Xcode beta is installed at `/Applications/Xcode-beta.app`. The regular Xcode is currently selected globally, so command-line builds should use `DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer`.
- The Share Sheet extension uses the shared app group `group.com.cajcodes.lightbulb`. If a physical-device build asks for signing repair, enable App Groups for both the app and the Share Extension target in Xcode.
- Home Screen widgets, Control Center controls, and a dedicated Action Button capture target are still next-pass work. The current system surfaces are Share Sheet, App Intent, and the custom URL route.

## Verified In Simulator

- Built with Xcode 27 beta build 27A5194q.
- Launched on iPhone 17 Pro Max iOS 27.0 simulator.
- Created text captures, opened the Photos picker, opened the direct camera UI, checked file import presentation, searched saved items, opened details, edited notes, manually related ideas, deleted, and confirmed persistence after relaunch.
- Confirmed the Share Extension target builds cleanly, is embedded inside the app, and declares activation support for text, URLs, images, and files.
- Launched on iPad mini A17 Pro iPadOS 27.0 simulator.
- Checked the adaptive split layout, sidebar, and Map view. The graph nodes stay inside the visible column in portrait.
- Verified the Tags tab on the iPhone 17 Pro Max simulator: migrated tags, Entities/Topics switcher, tag detail, visible rename, favorite toggle, Collection/List modes, and check-to-archive list behavior.
- Verified Share Sheet-style external writes refresh when returning to the app. The new shared capture appeared in Inbox, Search, Tags, and Map without force quitting.
- Verified tag reuse with groceries/shopping-list language. The second capture reused the existing `groceries` topic instead of creating a duplicate shopping tag.
- Physical iPhone 15 Pro Max was visible to Xcode as `ChrisPhone`, but device build stopped at signing because no development team is selected in the project.
- Physical iPad mini A17 Pro was not visible to Xcode from this session.

## Run It

```zsh
cd /Users/christopher/Local/lightbulb-app
DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer xcodebuild \
  -project Lightbulb.xcodeproj \
  -scheme Lightbulb \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max,OS=27.0' \
  build
```

Then open `Lightbulb.xcodeproj` in Xcode 27 beta and run the `Lightbulb` scheme on an iOS 27 simulator or your iOS 27 beta devices.

For physical devices, set your Apple development team in Signing & Capabilities first. The bundle identifier is `com.cajcodes.lightbulb`.

## Device Checklist

On the iPhone 15 Pro Max:

- Create a text capture.
- Create a text capture with a photo, a direct camera capture, and a file attachment.
- Paste a URL and save it.
- Share a Safari page into Lightbulb and confirm it auto-saves after the countdown.
- Return to Lightbulb after sharing and confirm the Inbox updates without force quitting.
- Search for a word from the capture or attachment metadata.
- Open Search, focus the field, then dismiss the keyboard with Done and by dragging the results.
- Open Tags, switch between Entities and Topics, rename a test tag, favorite/unfavorite it, and open its detail view.
- Set a test tag to List mode and check one item. It should leave the active list but remain findable in Search as Completed.
- Edit the raw note and save.
- Add additional notes in the detail view and confirm enrichment updates.
- Use the relationship search field to relate one Lightbulb to another.
- Delete a test capture.
- Force quit and relaunch to confirm persistence.
- Check the AI status panel for Foundation Models availability.

On the iPad mini A17 Pro:

- Rotate and resize if using Stage Manager.
- Open the Map tab and confirm nodes stay readable. Relationship lines appear when saved items have suggested relationships.
- Confirm Map nodes cluster by visible tag/topic labels and still open preview sheets.
- Open a related item from the graph.
- Confirm the capture sheet and detail editor use the larger screen cleanly.

## Not In This Pass Yet

- One-tap voice capture beside the text field
- Home Screen widgets for pinned notes or quick capture
- Control Center controls
- A dedicated Action Button target beyond the existing App Intent/Shortcut route

## Documentation Sources Checked

- [iOS & iPadOS 27 Beta Release Notes](https://developer.apple.com/documentation/ios-ipados-release-notes/ios-ipados-27-release-notes)
- [Xcode 27 Beta Release Notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes)
- [Adopting Liquid Glass](https://developer.apple.com/documentation/TechnologyOverviews/adopting-liquid-glass)
- [UIDesignRequiresCompatibility](https://developer.apple.com/documentation/bundleresources/information-property-list/uidesignrequirescompatibility)
- [App Extension Keys](https://developer.apple.com/library/archive/documentation/General/Reference/InfoPlistKeyReference/Articles/AppExtensionKeys.html)
- [PhotosPicker](https://developer.apple.com/documentation/photosui/photospicker)
- [UIImagePickerController camera source](https://developer.apple.com/documentation/uikit/uiimagepickercontroller/sourcetype-swift.enum/camera)
- [NSCameraUsageDescription](https://developer.apple.com/documentation/bundleresources/information-property-list/nscamerausagedescription)
