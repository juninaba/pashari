import AppKit

/// Names the format and audio of the next recording. Window and fullscreen
/// recordings start without showing them anywhere else. The submenu changes
/// the same preferences as Settings and the Record Area bar.
final class RecordingOptionsMenu: NSObject, NSMenuItemValidation {
    let item = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let defaults: UserDefaults
    private let requestMicrophone: @MainActor () async -> Bool
    private let formatItems: [NSMenuItem]
    private let audioHeader = NSMenuItem.sectionHeader(title: "")
    private let systemAudioItem: NSMenuItem
    private let microphoneItem: NSMenuItem

    init(
        defaults: UserDefaults = .standard,
        requestMicrophone: @escaping @MainActor () async -> Bool = { await MicrophonePermission.requestForToggle() }
    ) {
        self.defaults = defaults
        self.requestMicrophone = requestMicrophone
        formatItems = RecordingFormat.allCases.map { format in
            let item = NSMenuItem(title: format.label, action: #selector(chooseFormat), keyEquivalent: "")
            item.representedObject = format
            return item
        }
        systemAudioItem = NSMenuItem(
            title: String(localized: "System Audio"), action: #selector(toggleSystemAudio), keyEquivalent: ""
        )
        microphoneItem = NSMenuItem(
            title: String(localized: "Microphone"), action: #selector(toggleMicrophone), keyEquivalent: ""
        )
        super.init()

        let submenu = NSMenu()
        submenu.addItem(.sectionHeader(title: String(localized: "Format")))
        formatItems.forEach(submenu.addItem)
        submenu.addItem(.separator())
        submenu.addItem(audioHeader)
        submenu.addItem(systemAudioItem)
        submenu.addItem(microphoneItem)
        for item in formatItems + [systemAudioItem, microphoneItem] { item.target = self }
        item.submenu = submenu
    }

    private var format: RecordingFormat { Preferences.recordingFormat(in: defaults) }

    /// What will really be recorded: a GIF is silent, whatever sources are stored.
    private var audio: RecordingAudio {
        format.supportsAudio ? Preferences.recordingAudio(in: defaults) : .none
    }

    var symbol: String { audio.microphone ? "mic.fill" : "mic.slash" }

    func refresh() {
        item.title = summary
        item.setAccessibilityTitle(String(localized: "Recording options: \(item.title)"))
        for formatItem in formatItems {
            formatItem.state = formatItem.representedObject as? RecordingFormat == format ? .on : .off
        }
        audioHeader.title = format.supportsAudio
            ? String(localized: "Audio")
            : String(localized: "Audio is not available for GIF")
        systemAudioItem.state = audio.systemAudio ? .on : .off
        microphoneItem.state = audio.microphone ? .on : .off
    }

    private var summary: String {
        switch (audio.microphone, audio.systemAudio) {
        case (false, false): String(localized: "\(format.label) · No Audio")
        case (true, false): String(localized: "\(format.label) · Microphone On")
        case (false, true): String(localized: "\(format.label) · System Audio On")
        case (true, true): String(localized: "\(format.label) · Microphone and System Audio On")
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        formatItems.contains(menuItem) || format.supportsAudio
    }

    @objc private func chooseFormat(_ sender: NSMenuItem) {
        guard let format = sender.representedObject as? RecordingFormat else { return }
        Preferences.setRecordingFormat(format, in: defaults)
    }

    @objc private func toggleSystemAudio() {
        Preferences.setRecordSystemAudio(!audio.systemAudio, in: defaults)
    }

    @objc private func toggleMicrophone() {
        if audio.microphone {
            Preferences.setRecordMicrophone(false, in: defaults)
            return
        }
        Task {
            guard await requestMicrophone() else { return }
            Preferences.setRecordMicrophone(true, in: defaults)
        }
    }
}
