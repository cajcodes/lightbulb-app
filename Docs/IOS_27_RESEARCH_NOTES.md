# iOS 27 Research Notes

Checked before implementation on June 18, 2026.

## Toolchain

- Xcode 27 beta includes Swift 6.4 and SDKs for iOS 27 and iPadOS 27.
- Xcode 27 beta build installed locally: 27A5194q.
- The iOS Simulator SDK version is 27.0.
- The available iOS 27 simulator runtime is build 24A5355p.

## App-Building Notes

- iOS/iPadOS 27 apps built with the 27 SDK must include a launch screen key.
- iPad apps should support all four orientations to avoid continuous-resize issues in iPadOS 27 beta.
- Apps built with the latest SDK must use the scene-based lifecycle.

## SwiftUI Notes

- Standard SwiftUI controls, toolbars, tab bars, sheets, and popovers adopt the current Liquid Glass look when built with the latest SDK.
- Avoid hard-coded control sizes and custom backgrounds that fight system materials.
- `@State` has a new macro-backed implementation in Xcode 27. Do not set an initial value at the declaration and then override it in an initializer.
- `TabView` selection must always point at a visible tab in iOS/iPadOS 27 SDK builds.
- `@FocusState`, keyboard toolbar items, and explicit drag focus resets are used together for Search so the keyboard cannot permanently cover bottom navigation.
- During simulator UI testing, UIKit proofreading crashed while automated typing hit editable fields. The build disables Writing Tools on the affected text inputs until a later beta proves stable.
- The installed PhotosUI SwiftUI overlay includes `View.photosPicker(isPresented:selection:maxSelectionCount:matching:)`, which keeps the visible attachment control as a normal icon button while presenting the system picker.

## Capture And Extension Notes

- Share extensions use `NSExtensionPointIdentifier` value `com.apple.share-services`.
- The Share Extension activation dictionary supports separate limits for text, web URLs, images, and files.
- The main app refreshes the shared app-group archive when the scene becomes active so extension-written captures appear without force quitting.
- The Share Extension archive structs preserve tag catalogues and item tag IDs when rewriting the shared JSON file.
- Direct camera capture uses `UIImagePickerController.SourceType.camera`, guarded by `UIImagePickerController.isSourceTypeAvailable(_:)`.
- Camera access needs `NSCameraUsageDescription` in the app Info.plist.

## AI Notes

- `FoundationModels.framework` is present in the local iOS 27 SDK.
- `SystemLanguageModel.default`, `SystemLanguageModel.isAvailable`, `SystemLanguageModel.availability`, and `LanguageModelSession.respond(to:)` are present in the local SDK interface.
- Apple's beta notes warn that Private Cloud Compute may not work in simulators, so simulator testing must show graceful fallback.
- Enrichment prompts include a small existing tag catalogue. The local fallback also resolves normalized and alias-equivalent tag names such as `shopping list` into an existing `groceries` tag.

## Liquid Glass Notes

- Prefer standard controls first.
- Use custom `glassEffect` sparingly and only for important functional surfaces.
- Test light mode, dark mode, reduced transparency, and reduced motion on device.
- iOS 27 ignores `UIDesignRequiresCompatibility`, so the app should embrace the current system design rather than trying to pin the old look.
