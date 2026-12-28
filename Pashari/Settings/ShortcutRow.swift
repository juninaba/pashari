import AppKit
import KeyboardShortcuts
import SwiftUI

struct ShortcutRow: View {
    static let warningColor = Color(nsColor: EditorStyle.dynamic(
        light: NSColor(srgbRed: 150 / 255, green: 84 / 255, blue: 0, alpha: 1),
        dark: NSColor(srgbRed: 240 / 255, green: 176 / 255, blue: 92 / 255, alpha: 1)
    ))

    let title: LocalizedStringKey
    let name: KeyboardShortcuts.Name
    let conflicts: ShortcutConflicts

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            KeyboardShortcuts.Recorder(title, name: name) { _ in
                NotificationCenter.default.post(name: ShortcutConflicts.shortcutDidChange, object: nil)
            }
            .shortcutValidation { Hotkeys.validate($0, for: name) }
            if conflicts.names.contains(name) {
                Label("macOS uses these keys too", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Self.warningColor)
                    .padding(.top, -3)
                    .padding(.bottom, SettingsRowStyle.verticalPadding)
            }
        }
    }
}

struct ShortcutConflictHelp: View {
    let conflicts: ShortcutConflicts
    var names = Hotkeys.names

    var body: some View {
        if !conflicts.names.isDisjoint(with: names) {
            Divider()
            HStack(spacing: 12) {
                Text("Turn them off in macOS, or choose other keys here.")
                    .font(.system(size: 11))
                    .foregroundStyle(ShortcutRow.warningColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Open Keyboard Settings", action: conflicts.openMacOSShortcuts)
                    .buttonStyle(PillButtonStyle(isProminent: false))
                    .fixedSize()
            }
            .padding(.vertical, SettingsRowStyle.verticalPadding)
        }
    }
}
