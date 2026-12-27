import CoreGraphics
import Foundation

/// The hotkeys are not here: the KeyboardShortcuts package stores those
/// itself.
enum Preferences {
    private static let saveDirectoryKey = "saveDirectory"
    private static let appearanceKey = "appearance"
    private static let shutterSoundKey = "shutterSound"
    private static let playsCutoutSoundKey = "playsCutoutSound"
    private static let recordingAreaKey = "recordingArea"
    private static let recordingFormatKey = "recordingFormat"
    private static let recordSystemAudioKey = "recordSystemAudio"
    private static let recordMicrophoneKey = "recordMicrophone"
    private static let annotationColorKey = "annotationColor"
    private static let annotationSizeKey = "annotationSize"

    /// Posted when the app's standard recording audio preference changes so
    /// an open Settings window stays in sync with the recording bar.
    static let recordingAudioDidChangeNotification = Notification.Name("Pashari.recordingAudioDidChange")

    /// Posted when the app's standard recording format preference changes so
    /// an open Settings window stays in sync with the recording bar.
    static let recordingFormatDidChangeNotification = Notification.Name("Pashari.recordingFormatDidChange")

    /// Posted when the app's standard save folder changes so an open Settings
    /// window shows a folder picked while saving.
    static let saveDirectoryDidChangeNotification = Notification.Name("Pashari.saveDirectoryDidChange")

    /// Recordings are MP4 until the user picks GIF, from the recording bar or Settings.
    static func recordingFormat(in defaults: UserDefaults = .standard) -> RecordingFormat {
        defaults.string(forKey: recordingFormatKey).flatMap(RecordingFormat.init(rawValue:)) ?? .mp4
    }

    static func setRecordingFormat(_ format: RecordingFormat, in defaults: UserDefaults = .standard) {
        defaults.set(format.rawValue, forKey: recordingFormatKey)
        if defaults === UserDefaults.standard {
            NotificationCenter.default.post(name: recordingFormatDidChangeNotification, object: nil)
        }
    }

    /// Recordings are silent until the user turns system audio or the
    /// microphone on, from the recording bar or Settings.
    static func recordingAudio(in defaults: UserDefaults = .standard) -> RecordingAudio {
        RecordingAudio(
            systemAudio: defaults.bool(forKey: recordSystemAudioKey),
            microphone: defaults.bool(forKey: recordMicrophoneKey)
        )
    }

    static func setRecordSystemAudio(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: recordSystemAudioKey)
        notifyRecordingAudioChanged(in: defaults)
    }

    static func setRecordMicrophone(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: recordMicrophoneKey)
        notifyRecordingAudioChanged(in: defaults)
    }

    private static func notifyRecordingAudioChanged(in defaults: UserDefaults) {
        if defaults === UserDefaults.standard {
            NotificationCenter.default.post(name: recordingAudioDidChangeNotification, object: nil)
        }
    }

    /// The area recorded last, to start the next recording with: in points
    /// from the top-left corner of the display with `displayID`.
    static func recordingArea(in defaults: UserDefaults = .standard) -> (displayID: CGDirectDisplayID, rect: CGRect)? {
        guard
            let values = defaults.dictionary(forKey: recordingAreaKey),
            let displayID = values["display"] as? Int,
            let x = values["x"] as? Double,
            let y = values["y"] as? Double,
            let width = values["width"] as? Double,
            let height = values["height"] as? Double
        else { return nil }
        return (CGDirectDisplayID(truncatingIfNeeded: displayID), CGRect(x: x, y: y, width: width, height: height))
    }

    static func setRecordingArea(
        _ rect: CGRect,
        onDisplay displayID: CGDirectDisplayID,
        in defaults: UserDefaults = .standard
    ) {
        defaults.set(
            [
                "display": Int(displayID),
                "x": Double(rect.minX),
                "y": Double(rect.minY),
                "width": Double(rect.width),
                "height": Double(rect.height),
            ],
            forKey: recordingAreaKey
        )
    }

    /// Silent until the user picks a sound.
    static func shutterSound(in defaults: UserDefaults = .standard) -> ShutterSound {
        defaults.string(forKey: shutterSoundKey).flatMap(ShutterSound.init(rawValue:)) ?? .off
    }

    static func setShutterSound(_ sound: ShutterSound, in defaults: UserDefaults = .standard) {
        defaults.set(sound.rawValue, forKey: shutterSoundKey)
    }

    /// Whether a sound says that a background has been removed. Silent until
    /// the user turns it on.
    static func playsCutoutSound(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: playsCutoutSoundKey)
    }

    static func setPlaysCutoutSound(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: playsCutoutSoundKey)
    }

    /// As in macOS until the user picks Light or Dark.
    static func appearance(in defaults: UserDefaults = .standard) -> AppAppearance {
        defaults.string(forKey: appearanceKey).flatMap(AppAppearance.init(rawValue:)) ?? .system
    }

    static func setAppearance(_ appearance: AppAppearance, in defaults: UserDefaults = .standard) {
        defaults.set(appearance.rawValue, forKey: appearanceKey)
    }

    /// The colour chosen last in the annotation editor, to start the next one
    /// with.
    static func annotationColor(in defaults: UserDefaults) -> AnnotationColor {
        defaults.string(forKey: annotationColorKey).flatMap(AnnotationColor.init(rawValue:)) ?? .red
    }

    static func setAnnotationColor(_ color: AnnotationColor, in defaults: UserDefaults) {
        defaults.set(color.rawValue, forKey: annotationColorKey)
    }

    /// The thickness and text size chosen last in the annotation editor.
    static func annotationSize(in defaults: UserDefaults) -> StrokeSize {
        defaults.string(forKey: annotationSizeKey).flatMap(StrokeSize.init(rawValue:)) ?? .medium
    }

    static func setAnnotationSize(_ size: StrokeSize, in defaults: UserDefaults) {
        defaults.set(size.rawValue, forKey: annotationSizeKey)
    }

    /// This is the Desktop until the user picks another folder. The folder
    /// may be gone, for example with the drive it is on: to save, get it from
    /// `SaveFolder.resolve`.
    static func saveDirectory(in defaults: UserDefaults = .standard) -> URL {
        guard let path = defaults.string(forKey: saveDirectoryKey) else {
            return desktopDirectory
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    static func setSaveDirectory(_ url: URL, in defaults: UserDefaults = .standard) {
        defaults.set(url.path, forKey: saveDirectoryKey)
        if defaults === UserDefaults.standard {
            NotificationCenter.default.post(name: saveDirectoryDidChangeNotification, object: nil)
        }
    }

    static var desktopDirectory: URL {
        FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
    }
}
