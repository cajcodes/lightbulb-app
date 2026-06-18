import SwiftUI

extension View {
    func lightbulbTextInputSafety() -> some View {
        self
            .autocorrectionDisabled()
            .writingToolsBehavior(.disabled)
            .writingToolsAffordanceVisibility(.hidden)
    }
}
