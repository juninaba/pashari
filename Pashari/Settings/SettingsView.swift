import AppKit
import KeyboardShortcuts
import SwiftUI

struct SettingsView: View {
    private static let errorRed = Color(nsColor: EditorStyle.dynamic(
        light: NSColor(srgbRed: 196 / 255, green: 52 / 255, blue: 40 / 255, alpha: 1),
        dark: ThumbnailStyle.Colors.dark.warning
    ))
    private static let quietText = Color(nsColor: EditorStyle.dynamic(
        light: NSColor(white: 0, alpha: 0.6),
        dark: NSColor(white: 1, alpha: 0.6)
    ))
    private static let windowWidth: CGFloat = 840

    @Bindable var model: SettingsModel
    var conflicts = ShortcutConflicts()

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            ViewThatFits(in: .vertical) {
                desk.fixedSize(horizontal: false, vertical: true)
                ScrollView { desk }
            }
        }
        .frame(width: Self.windowWidth)
    }

    private var desk: some View {
        settings
            .padding(20)
            .background(SettingsDesk())
    }

    private var settings: some View {
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 18) {
                generalSection
                saveLocationSection
                soundsSection
                recordingSection
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 18) {
                captureShortcutsSection
                recordingShortcutsSection
            }
            .frame(maxWidth: .infinity)
        }
        // Matches the shortcut fields, which are capsules from macOS 26. Earlier
        // versions ignore it and round the corners of every control alike.
        .buttonBorderShape(.capsule)
        .labeledContentStyle(SettingsRowStyle())
    }

    private var generalSection: some View {
        section("General") {
            SettingsSwitch("Launch at login", isOn: $model.launchAtLogin)
                .onChange(of: model.launchAtLogin) { _, newValue in
                    setLaunchAtLogin(newValue)
                }
            if let launchAtLoginError = model.launchAtLoginError {
                Text(launchAtLoginError)
                    .font(.footnote)
                    .foregroundStyle(Self.errorRed)
                    .padding(.bottom, SettingsRowStyle.verticalPadding)
            }

            Divider()

            LabeledContent("Appearance") {
                Picker("Appearance", selection: $model.appearance) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.label).tag(appearance)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .onChange(of: model.appearance) { _, newValue in
                    Preferences.setAppearance(newValue)
                    newValue.apply()
                }
            }
        }
    }

    private var saveLocationSection: some View {
        section("Save Location") {
            LabeledContent("Screenshots and recordings") {
                HStack(spacing: 8) {
                    Text(FileManager.default.displayName(atPath: model.saveDirectory.path))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(Self.quietText)
                        .textSelection(.enabled)
                        .help(model.saveDirectory.path)
                    Button("Choose…") {
                        chooseSaveDirectory()
                    }
                    .fixedSize()
                }
            }
            if !model.isSaveDirectoryAvailable {
                Text("This folder is not available. Reconnect its drive or choose another folder.")
                    .font(.footnote)
                    .foregroundStyle(Self.errorRed)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, SettingsRowStyle.verticalPadding)
            }
        }
    }

    private var soundsSection: some View {
        section("Sounds") {
            LabeledContent("Shutter sound") {
                HStack(spacing: 8) {
                    Button("Play Shutter Sound", systemImage: "play.fill") {
                        model.shutterSound.play()
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.circle)
                    .help("Play Shutter Sound")
                    .disabled(model.shutterSound == .off)
                    Picker("Shutter sound", selection: $model.shutterSound) {
                        ForEach(ShutterSound.allCases) { sound in
                            Text(sound.label).tag(sound)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                    .onChange(of: model.shutterSound) { _, newValue in
                        Preferences.setShutterSound(newValue)
                        newValue.play()
                    }
                }
            }

            Divider()

            SettingsSwitch("Background removal sound", isOn: $model.playsCutoutSound)
                .onChange(of: model.playsCutoutSound) { _, newValue in
                    Preferences.setPlaysCutoutSound(newValue)
                    if newValue { CutoutSound.play() }
                }
        }
    }

    private var recordingSection: some View {
        section("Recording") {
            LabeledContent("Format") {
                HStack(spacing: 8) {
                    if !model.recordingFormat.supportsAudio {
                        Text("Audio is not available for GIF")
                            .foregroundStyle(Self.quietText)
                    }
                    Picker("Format", selection: Binding(
                        get: { model.recordingFormat },
                        set: { setRecordingFormat($0) }
                    )) {
                        ForEach(RecordingFormat.allCases) { format in
                            Text(format.label).tag(format)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                }
            }

            Divider()

            SettingsSwitch("System audio", isOn: Binding(
                get: { model.recordingFormat.supportsAudio && model.recordingAudio.systemAudio },
                set: { setRecordSystemAudio($0) }
            ))
            .disabled(!model.recordingFormat.supportsAudio)

            Divider()

            SettingsSwitch("Microphone", isOn: Binding(
                get: { model.recordingFormat.supportsAudio && model.recordingAudio.microphone },
                set: { setRecordMicrophone($0) }
            ))
            .disabled(model.isRequestingMicrophonePermission || !model.recordingFormat.supportsAudio)
        }
    }

    private var captureShortcutsSection: some View {
        section("Capture Shortcuts") {
            shortcutRecorder("Capture Area", name: .captureArea)
            Divider()
            shortcutRecorder("Capture Window", name: .captureWindow)
            Divider()
            shortcutRecorder("Capture Fullscreen", name: .captureFullscreen)
            Divider()
            shortcutRecorder("Capture Scrolling Area", name: .captureScrollingArea)
            Divider()
            shortcutRecorder("Copy Text from Screen", name: .captureText)
            ShortcutConflictHelp(conflicts: conflicts, names: [
                .captureArea, .captureWindow, .captureFullscreen, .captureScrollingArea, .captureText,
            ])
        }
    }

    private var recordingShortcutsSection: some View {
        section("Recording Shortcuts") {
            shortcutRecorder("Record Area", name: .recordArea)
            Divider()
            shortcutRecorder("Record Window", name: .recordWindow)
            Divider()
            shortcutRecorder("Record Fullscreen", name: .recordFullscreen)
            ShortcutConflictHelp(conflicts: conflicts, names: [.recordArea, .recordWindow, .recordFullscreen])
        }
    }

    private func shortcutRecorder(_ title: LocalizedStringKey, name: KeyboardShortcuts.Name) -> some View {
        ShortcutRow(title: title, name: name, conflicts: conflicts)
    }

    private func section<Content: View>(
        _ title: LocalizedStringKey,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .padding(.leading, 4)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(.horizontal, 14)
            .background(SettingsCard())
        }
    }

    private func chooseSaveDirectory() {
        guard let folder = SaveFolder.choose(startingAt: model.saveDirectory) else { return }
        // `SettingsWindowController` hears of the change and reloads the model.
        Preferences.setSaveDirectory(folder)
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        guard enabled != LaunchAtLogin.isEnabled else { return }
        do {
            try LaunchAtLogin.setEnabled(enabled)
            model.launchAtLoginError = nil
        } catch {
            model.launchAtLoginError = error.localizedDescription
            model.launchAtLogin = LaunchAtLogin.isEnabled
        }
    }

    private func setRecordingFormat(_ format: RecordingFormat) {
        model.recordingFormat = format
        Preferences.setRecordingFormat(format)
    }

    private func setRecordSystemAudio(_ enabled: Bool) {
        model.recordingAudio.systemAudio = enabled
        Preferences.setRecordSystemAudio(enabled)
    }

    private func setRecordMicrophone(_ enabled: Bool) {
        guard !model.isRequestingMicrophonePermission else { return }
        if !enabled {
            model.recordingAudio.microphone = false
            Preferences.setRecordMicrophone(false)
            return
        }
        model.isRequestingMicrophonePermission = true
        Task {
            defer { model.isRequestingMicrophonePermission = false }
            guard await MicrophonePermission.requestForToggle() else { return }
            model.recordingAudio.microphone = true
            Preferences.setRecordMicrophone(true)
        }
    }
}

struct SettingsRowStyle: LabeledContentStyle {
    static let verticalPadding: CGFloat = 9

    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            configuration.content
                .frame(maxWidth: .infinity, alignment: .trailing)
        } label: {
            configuration.label
        }
        .labeledContentStyle(.automatic)
        .padding(.vertical, Self.verticalPadding)
    }
}

private struct SettingsSwitch: View {
    let title: LocalizedStringKey
    @Binding var isOn: Bool

    init(_ title: LocalizedStringKey, isOn: Binding<Bool>) {
        self.title = title
        _isOn = isOn
    }

    var body: some View {
        // A switch lays itself out as a LabeledContent, so the style also gives
        // the row its padding.
        Toggle(title, isOn: $isOn)
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(EditorStyle.accent)
            .labeledContentStyle(SettingsSwitchRowStyle())
    }
}

/// The system draws the track of a switch that is off so faintly that it nearly
/// vanishes on the card, so a darker one lies behind it.
private struct SettingsSwitchRowStyle: LabeledContentStyle {
    private static let track = Color(nsColor: EditorStyle.dynamic(
        light: NSColor(srgbRed: 158 / 255, green: 154 / 255, blue: 146 / 255, alpha: 1),
        dark: NSColor(srgbRed: 112 / 255, green: 110 / 255, blue: 107 / 255, alpha: 1)
    ))

    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        LabeledContent {
            configuration.content
                .background(Capsule().fill(Self.track).opacity(isEnabled ? 1 : 0))
        } label: {
            configuration.label
        }
        .labeledContentStyle(SettingsRowStyle())
    }
}

struct SettingsCard: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let colors = colorScheme == .dark ? ThumbnailStyle.Colors.dark : .light
        let shape = RoundedRectangle(cornerRadius: ThumbnailStyle.cornerRadius, style: .continuous)
        shape
            .fill(Color(cgColor: colors.paper))
            .overlay(shape.strokeBorder(Color(cgColor: colors.edge), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
    }
}

struct SettingsDesk: NSViewRepresentable {
    func makeNSView(context: Context) -> EditorDeskView {
        EditorDeskView()
    }

    func updateNSView(_ nsView: EditorDeskView, context: Context) {}
}
