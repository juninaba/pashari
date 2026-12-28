import SwiftUI

/// Sits in the title bar, beside the window buttons.
struct SettingsHeader: View {
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 7) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                // VoiceOver already reads this as the window's title.
                Text("Pashari Settings")
                    .font(.system(size: 13, weight: .semibold))
                    .accessibilityHidden(true)
                if let version = Self.version {
                    Text("Version \(version)")
                        .font(.system(size: 11))
                        .foregroundStyle((colorScheme == .dark ? Color.white : .black).opacity(0.6))
                }
            }
        }
        .padding(.leading, 8)
        .fixedSize()
    }
}
