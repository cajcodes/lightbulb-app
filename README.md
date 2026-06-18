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
- Paperclip attachment flow for photos, files, and a simulator sample screenshot
- OCR for image attachments through Vision
- Raw capture preservation before enrichment
- Local persistence across relaunches
- Generated title, summary, tags, entities, topics, and relationship suggestions
- Foundation Models availability check with visible local fallback
- Keyword search and local meaning search fallback
- Detail view with raw content, AI metadata, attachments, edit, and delete
- Adaptive iPad layout with a relationship graph/canvas
- App Intent for adding text through Shortcuts/Siri surfaces where available
- `lightbulb://capture?text=...` URL capture route
- iOS 27 launch screen key and app icon assets

## Current Beta Notes

- Foundation Models is present in the iOS 27 SDK, but Apple notes that simulator support can be limited. If the local model is unavailable, Lightbulb shows a fallback state and uses deterministic local enrichment.
- Private Cloud Compute may not work in simulators according to Apple's iOS/iPadOS 27 beta notes, so this app does not depend on it.
- iOS 27 beta 1 hit a UIKit proofreading crash while simulator automation typed into editable fields. The app disables Writing Tools on its capture/search/edit text inputs for now.
- iOS/iPadOS 27 apps built with the latest SDK must include a launch screen. This project includes `UILaunchScreen`.
- iPad apps built with the iOS 27 SDK should declare all four orientations for continuous resizing. This project does that.
- Xcode beta is installed at `/Applications/Xcode-beta.app`. The regular Xcode is currently selected globally, so command-line builds should use `DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer`.
- A full Share Sheet extension is not included in this cut. The working system-surface fallbacks are App Intents and the custom URL capture route.

## Verified In Simulator

- Built with Xcode 27 beta build 27A5194q.
- Launched on iPhone 17 Pro Max iOS 27.0 simulator.
- Created text captures, attached the sample screenshot, confirmed OCR text is written, searched saved items, opened details, edited, deleted, and confirmed persistence after relaunch.
- Launched on iPad mini A17 Pro iPadOS 27.0 simulator.
- Checked the adaptive split layout, sidebar, and Map view. The graph nodes stay inside the visible column in portrait.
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
- Create a text capture with the sample screenshot attachment.
- Paste a URL and save it.
- Search for a word from the screenshot.
- Edit the raw note and save.
- Delete a test capture.
- Force quit and relaunch to confirm persistence.
- Check the AI status panel for Foundation Models availability.

On the iPad mini A17 Pro:

- Rotate and resize if using Stage Manager.
- Open the Map tab and confirm nodes stay readable. Relationship lines appear when saved items have suggested relationships.
- Open a related item from the graph.
- Confirm the capture sheet and detail editor use the larger screen cleanly.

## Documentation Sources Checked

- [iOS & iPadOS 27 Beta Release Notes](https://developer.apple.com/documentation/ios-ipados-release-notes/ios-ipados-27-release-notes)
- [Xcode 27 Beta Release Notes](https://developer.apple.com/documentation/xcode-release-notes/xcode-27-release-notes)
- [Adopting Liquid Glass](https://developer.apple.com/documentation/TechnologyOverviews/adopting-liquid-glass)
- [UIDesignRequiresCompatibility](https://developer.apple.com/documentation/bundleresources/information-property-list/uidesignrequirescompatibility)
