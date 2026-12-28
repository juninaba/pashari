import AppKit
import KeyboardShortcuts
import SwiftUI

struct SettingsView: View {
    private static let errorRed = Color(red: 196 / 255, green: 52 / 255, blue: 40 / 255)
    private static let quietText = Color.black.opacity(0.6)
    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private static let windowWidth: CGFloat = 840

    @Bindable var model: SettingsModel
    var conflicts = ShortcutConflicts()
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            header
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

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 36, height: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text("Pashari Settings")
                    .font(.system(size: 15, weight: .semibold))
                if let version = Self.version {
                    Text("Version \(version)")
                        .font(.system(size: 11))
                        .foregroundStyle((colorScheme == .dark ? Color.white : .black).opacity(0.6))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .frame(height: EditorToolbarView.height)
        .background(Color(nsColor: EditorStyle.header))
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
        .labeledContentStyle(SettingsRowStyle())
    }

    private var generalSection: some View {
        section("General") {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: $model.launchAtLogin) {
                    Text("Launch at login")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(EditorStyle.accent)
                .onChange(of: model.launchAtLogin) { _, newValue in
                    setLaunchAtLogin(newValue)
                }
                if let launchAtLoginError = model.launchAtLoginError {
                    Text(launchAtLoginError)
                        .font(.footnote)
                        .foregroundStyle(Self.errorRed)
                }
            }
            .padding(.vertical, SettingsRowStyle.verticalPadding)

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
                    .buttonStyle(PillButtonStyle(isProminent: false))
                    .fixedSize()
                }
            }
        }
    }

    private var soundsSection: some View {
        section("Sounds") {
            LabeledContent("Shutter sound") {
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

            Divider()

            Toggle(isOn: $model.playsCutoutSound) {
                Text("Background removal sound")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(EditorStyle.accent)
            .padding(.vertical, SettingsRowStyle.verticalPadding)
            .onChange(of: model.playsCutoutSound) { _, newValue in
                Preferences.setPlaysCutoutSound(newValue)
                if newValue { CutoutSound.play() }
            }
        }
    }

    private var recordingSection: some View {
        section("Recording") {
            LabeledContent("Format") {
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

            Divider()

            Toggle(isOn: Binding(
                get: { model.recordingFormat.supportsAudio && model.recordingAudio.systemAudio },
                set: { setRecordSystemAudio($0) }
            )) {
                Text("System audio")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(EditorStyle.accent)
            .disabled(!model.recordingFormat.supportsAudio)
            .padding(.vertical, SettingsRowStyle.verticalPadding)

            Divider()

            Toggle(isOn: Binding(
                get: { model.recordingFormat.supportsAudio && model.recordingAudio.microphone },
                set: { setRecordMicrophone($0) }
            )) {
                Text("Microphone")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .tint(EditorStyle.accent)
            .disabled(model.isRequestingMicrophonePermission || !model.recordingFormat.supportsAudio)
            .padding(.vertical, SettingsRowStyle.verticalPadding)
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
            shortcutRecorder("Capture Text", name: .captureText)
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
            .environment(\.colorScheme, .light)
        }
    }

    private func chooseSaveDirectory() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = model.saveDirectory
        panel.prompt = String(localized: "Choose")
        panel.message = String(localized: "Choose the folder Pashari saves screenshots and recordings to.")

        if ModalPresentation.run({ panel.runModal() }) == .OK, let url = panel.url {
            Preferences.setSaveDirectory(url)
            model.saveDirectory = url
        }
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

struct SettingsCard: View {
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: ThumbnailStyle.cornerRadius, style: .continuous)
        shape
            .fill(Color(cgColor: ThumbnailStyle.paper))
            .overlay(shape.strokeBorder(Color.black.opacity(0.12), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
    }
}

struct SettingsDesk: NSViewRepresentable {
    func makeNSView(context: Context) -> EditorDeskView {
        EditorDeskView()
    }

    func updateNSView(_ nsView: EditorDeskView, context: Context) {}
}
