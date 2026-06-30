import SwiftUI

extension Color {
    init(lightbulbCircuitColorName name: String) {
        switch name {
        case "teal": self = .teal
        case "blue": self = .blue
        case "green": self = .green
        case "pink": self = .pink
        case "indigo": self = .indigo
        case "mint": self = .mint
        case "red": self = .red
        case "cyan": self = .cyan
        case "purple": self = .purple
        default: self = .orange
        }
    }
}

extension Text {
    func profileChip() -> some View {
        self
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(.thinMaterial, in: Capsule())
            .foregroundStyle(.secondary)
    }
}
