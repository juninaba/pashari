import Foundation
import Observation

/// The window is kept for the life of the app, and these values can change
/// while it is closed: an external drive with the save folder on it can be
/// unplugged, the login item can be turned off in System Settings, and
/// recording audio toggles can be changed from the recording bar. So they are
/// read again each time Settings opens (see `SettingsWindowController.show`).
/// Only Settings changes the appearance and the sounds, so they are read once.
@Observable
final class SettingsModel {
    var launchAtLogin: Bool
    private(set) var saveDirectory: URL
    private(set) var isSaveDirectoryAvailable: Bool
    var shutterSound = Preferences.shutterSound()
    var playsCutoutSound = Preferences.playsCutoutSound()
    var appearance = Preferences.appearance()
    var recordingFormat: RecordingFormat
    var recordingAudio: RecordingAudio
    var isRequestingMicrophonePermission = false
    var launchAtLoginError: String?

    private let readLaunchAtLogin: @MainActor () -> Bool
    private let readSaveDirectory: @MainActor () -> URL
    private let readRecordingFormat: @MainActor () -> RecordingFormat
    private let readRecordingAudio: @MainActor () -> RecordingAudio

    init(
        readLaunchAtLogin: @escaping @MainActor () -> Bool = { LaunchAtLogin.isEnabled },
        readSaveDirectory: @escaping @MainActor () -> URL = { Preferences.saveDirectory() },
        readRecordingFormat: @escaping @MainActor () -> RecordingFormat = { Preferences.recordingFormat() },
        readRecordingAudio: @escaping @MainActor () -> RecordingAudio = { Preferences.recordingAudio() }
    ) {
        self.readLaunchAtLogin = readLaunchAtLogin
        self.readSaveDirectory = readSaveDirectory
        self.readRecordingFormat = readRecordingFormat
        self.readRecordingAudio = readRecordingAudio
        launchAtLogin = readLaunchAtLogin()
        let saveDirectory = readSaveDirectory()
        self.saveDirectory = saveDirectory
        isSaveDirectoryAvailable = SaveFolder.isAvailable(saveDirectory)
        recordingFormat = readRecordingFormat()
        recordingAudio = readRecordingAudio()
    }

    func reload() {
        launchAtLogin = readLaunchAtLogin()
        reloadSaveDirectory()
        recordingFormat = readRecordingFormat()
        recordingAudio = readRecordingAudio()
        launchAtLoginError = nil
    }

    func reloadSaveDirectory() {
        saveDirectory = readSaveDirectory()
        isSaveDirectoryAvailable = SaveFolder.isAvailable(saveDirectory)
    }

    func reloadRecordingFormat() {
        recordingFormat = readRecordingFormat()
    }

    func reloadRecordingAudio() {
        recordingAudio = readRecordingAudio()
    }
}
