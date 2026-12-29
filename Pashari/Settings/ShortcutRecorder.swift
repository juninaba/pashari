import KeyboardShortcuts
import SwiftUI

/// `KeyboardShortcuts.Recorder` with our own words in an empty field. The
/// package says "Record Shortcut", which next to "Record Area" reads as
/// recording a video.
struct ShortcutRecorder: View {
    let title: LocalizedStringKey
    let name: KeyboardShortcuts.Name
    let onChange: () -> Void

    var body: some View {
        LabeledContent(title) {
            ShortcutField(name: name, onChange: onChange)
        }
    }
}

private struct ShortcutField: NSViewRepresentable {
    let name: KeyboardShortcuts.Name
    let onChange: () -> Void

    final class Coordinator {
        var placeholderObservation: NSKeyValueObservation?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> KeyboardShortcuts.RecorderCocoa {
        let recorder = KeyboardShortcuts.RecorderCocoa(for: name) { _ in onChange() }
        context.coordinator.placeholderObservation = recorder.replaceEmptyPlaceholder(
            with: String(localized: "Set Shortcut")
        )
        return recorder
    }

    func updateNSView(_ recorder: KeyboardShortcuts.RecorderCocoa, context: Context) {
        let name = name
        recorder.shortcutName = name
        recorder.validateShortcut = { Hotkeys.validate($0, for: name) }
    }
}

extension KeyboardShortcuts.RecorderCocoa {
    /// Call on a new recorder, which still shows the package's words for an
    /// empty field. The recorder puts them back each time recording ends, so
    /// they are replaced for as long as the returned observation lives. The
    /// "Press Shortcut" shown while recording stays.
    func replaceEmptyPlaceholder(with text: String) -> NSKeyValueObservation {
        let packageText = placeholderString
        return observe(\.placeholderString, options: .initial) { recorder, _ in
            MainActor.assumeIsolated {
                guard text != packageText, recorder.placeholderString == packageText else { return }
                recorder.placeholderString = text
            }
        }
    }
}
