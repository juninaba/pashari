import Foundation
import Testing

@testable import Pashari

@MainActor
struct PreferencesTests {
    @Test func theSaveFolderIsTheDesktopUntilOneIsChosen() {
        let defaults = makeDefaults()

        #expect(Preferences.saveDirectory(in: defaults).path == Preferences.desktopDirectory.path)
    }

    @Test func aChosenFolderIsRemembered() throws {
        let defaults = makeDefaults()
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        Preferences.setSaveDirectory(folder, in: defaults)

        #expect(Preferences.saveDirectory(in: defaults).path == folder.path)
    }

    /// The folder is gone, or a file has taken its place.
    @Test(arguments: [false, true])
    func aChosenFolderThatIsNotAvailableIsNeverReplacedUnasked(byAFile: Bool) throws {
        let defaults = makeDefaults()
        let folder = try makeFolder()
        let another = try makeFolder()
        defer { for url in [folder, another] { try? FileManager.default.removeItem(at: url) } }
        Preferences.setSaveDirectory(folder, in: defaults)
        try FileManager.default.removeItem(at: folder)
        if byAFile { try Data("x".utf8).write(to: folder) }

        // Cancelled: nowhere to save, and the choice stays for when the
        // folder is back.
        var askedAbout: [String] = []
        #expect(SaveFolder.resolve(in: defaults) { askedAbout.append($0.path); return nil } == nil)
        #expect(askedAbout == [folder.path])
        #expect(Preferences.saveDirectory(in: defaults).path == folder.path)

        #expect(SaveFolder.resolve(in: defaults) { _ in another }?.path == another.path)
        #expect(Preferences.saveDirectory(in: defaults).path == another.path)
    }

    @Test func savingWritesIntoTheChosenFolder() async throws {
        let defaults = makeDefaults()
        let folder = try makeFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        Preferences.setSaveDirectory(folder, in: defaults)
        let screenshot = Screenshot(
            image: TestImages.make(width: 20, height: 10),
            scale: 1,
            capturedAt: Date()
        )

        let resolved = SaveFolder.resolve(in: defaults) { _ in
            Issue.record("Asked for another folder")
            return nil
        }
        let url = try await ScreenshotWriter.save(screenshot, in: try #require(resolved))

        #expect(url.deletingLastPathComponent().path == folder.path)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func capturesAreSilentUntilAShutterSoundIsChosen() {
        let defaults = makeDefaults()

        #expect(Preferences.shutterSound(in: defaults) == .off)
    }

    @Test(arguments: ShutterSound.allCases)
    func aChosenShutterSoundIsRemembered(_ sound: ShutterSound) {
        let defaults = makeDefaults()

        Preferences.setShutterSound(sound, in: defaults)

        #expect(Preferences.shutterSound(in: defaults) == sound)
    }

    @Test func removingABackgroundIsSilentUntilItsSoundIsTurnedOn() {
        let defaults = makeDefaults()
        #expect(!Preferences.playsCutoutSound(in: defaults))

        Preferences.setPlaysCutoutSound(true, in: defaults)

        #expect(Preferences.playsCutoutSound(in: defaults))
    }

    @Test func theAppearanceFollowsTheSystemUntilOneIsChosen() {
        let defaults = makeDefaults()

        #expect(Preferences.appearance(in: defaults) == .system)
    }

    @Test(arguments: AppAppearance.allCases)
    func aChosenAppearanceIsRemembered(_ appearance: AppAppearance) {
        let defaults = makeDefaults()

        Preferences.setAppearance(appearance, in: defaults)

        #expect(Preferences.appearance(in: defaults) == appearance)
    }

    @Test func theAreaRecordedLastIsRemembered() throws {
        let defaults = makeDefaults()
        #expect(Preferences.recordingArea(in: defaults) == nil)

        Preferences.setRecordingArea(CGRect(x: 10, y: 20, width: 300, height: 200), onDisplay: 42, in: defaults)

        let area = try #require(Preferences.recordingArea(in: defaults))
        #expect(area.displayID == 42)
        #expect(area.rect == CGRect(x: 10, y: 20, width: 300, height: 200))
    }

    @Test func recordingFormatDefaultsToMP4() {
        let defaults = makeDefaults()

        #expect(Preferences.recordingFormat(in: defaults) == .mp4)
    }

    @Test(arguments: RecordingFormat.allCases)
    func chosenRecordingFormatIsRemembered(_ format: RecordingFormat) {
        let defaults = makeDefaults()

        Preferences.setRecordingFormat(format, in: defaults)

        #expect(Preferences.recordingFormat(in: defaults) == format)
    }

    @Test func recordingAudioIsOffByDefault() {
        let defaults = makeDefaults()

        #expect(Preferences.recordingAudio(in: defaults) == .none)
    }

    @Test func updatingOneRecordingAudioSourcePreservesTheOther() {
        let defaults = makeDefaults()

        Preferences.setRecordSystemAudio(true, in: defaults)
        #expect(Preferences.recordingAudio(in: defaults) == RecordingAudio(systemAudio: true, microphone: false))

        Preferences.setRecordMicrophone(true, in: defaults)
        #expect(Preferences.recordingAudio(in: defaults) == RecordingAudio(systemAudio: true, microphone: true))

        Preferences.setRecordSystemAudio(false, in: defaults)
        #expect(Preferences.recordingAudio(in: defaults) == RecordingAudio(systemAudio: false, microphone: true))
    }

    @Test func settingsShowWhatChangedWhileTheyWereClosed() throws {
        let system = FakeSettings()
        let folder = try makeFolder()
        system.saveDirectory = folder
        system.launchAtLogin = true
        system.recordingFormat = .mp4
        system.recordingAudio = RecordingAudio(systemAudio: true, microphone: false)
        let model = SettingsModel(
            readLaunchAtLogin: { system.launchAtLogin },
            readSaveDirectory: { system.saveDirectory },
            readRecordingFormat: { system.recordingFormat },
            readRecordingAudio: { system.recordingAudio }
        )
        model.launchAtLoginError = "An earlier attempt failed"
        #expect(model.isSaveDirectoryAvailable)

        // The save folder is gone, as with its drive, the login item is
        // turned off in System Settings, and recording format and audio were
        // changed from the recording bar.
        try FileManager.default.removeItem(at: folder)
        system.launchAtLogin = false
        system.recordingFormat = .gif
        system.recordingAudio = RecordingAudio(systemAudio: true, microphone: true)
        model.reload()

        #expect(model.saveDirectory == folder)
        #expect(!model.isSaveDirectoryAvailable)
        #expect(!model.launchAtLogin)
        #expect(model.recordingFormat == .gif)
        #expect(model.recordingAudio == RecordingAudio(systemAudio: true, microphone: true))
        #expect(model.launchAtLoginError == nil)
    }

    // MARK: - Helpers

    private final class FakeSettings {
        var saveDirectory = Preferences.desktopDirectory
        var launchAtLogin = false
        var recordingFormat: RecordingFormat = .mp4
        var recordingAudio = RecordingAudio.none
    }

    /// A settings store used by one test only, so nothing here touches the
    /// real settings of the app.
    private func makeDefaults() -> UserDefaults {
        let name = "pashari-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return defaults
    }

    private func makeFolder() throws -> URL {
        // Resolving symlinks makes the path comparable: on macOS the
        // temporary directory is reached through a symlink (/var to
        // /private/var).
        let url = FileManager.default.temporaryDirectory
            .appending(path: "pashari-tests-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
