import CoreGraphics
import Foundation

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

    static let recordingAudioDidChangeNotification = Notification.Name("Pashari.recordingAudioDidChange")

    static let recordingFormatDidChangeNotification = Notification.Name("Pashari.recordingFormatDidChange")

    static let saveDirectoryDidChangeNotification = Notification.Name("Pashari.saveDirectoryDidChange")

    static func recordingFormat(in defaults: UserDefaults = .standard) -> RecordingFormat {
        defaults.string(forKey: recordingFormatKey).flatMap(RecordingFormat.init(rawValue:)) ?? .mp4
    }

    static func setRecordingFormat(_ format: RecordingFormat, in defaults: UserDefaults = .standard) {
        defaults.set(format.rawValue, forKey: recordingFormatKey)
        if defaults === UserDefaults.standard {
            NotificationCenter.default.post(name: recordingFormatDidChangeNotification, object: nil)
        }
    }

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

    static func shutterSound(in defaults: UserDefaults = .standard) -> ShutterSound {
        defaults.string(forKey: shutterSoundKey).flatMap(ShutterSound.init(rawValue:)) ?? .off
    }

    static func setShutterSound(_ sound: ShutterSound, in defaults: UserDefaults = .standard) {
        defaults.set(sound.rawValue, forKey: shutterSoundKey)
    }

    static func playsCutoutSound(in defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: playsCutoutSoundKey)
    }

    static func setPlaysCutoutSound(_ enabled: Bool, in defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: playsCutoutSoundKey)
    }

    static func appearance(in defaults: UserDefaults = .standard) -> AppAppearance {
        defaults.string(forKey: appearanceKey).flatMap(AppAppearance.init(rawValue:)) ?? .system
    }

    static func setAppearance(_ appearance: AppAppearance, in defaults: UserDefaults = .standard) {
        defaults.set(appearance.rawValue, forKey: appearanceKey)
    }

    static func annotationColor(in defaults: UserDefaults) -> AnnotationColor {
        defaults.string(forKey: annotationColorKey).flatMap(AnnotationColor.init(rawValue:)) ?? .red
    }

    static func setAnnotationColor(_ color: AnnotationColor, in defaults: UserDefaults) {
        defaults.set(color.rawValue, forKey: annotationColorKey)
    }

    static func annotationSize(in defaults: UserDefaults) -> StrokeSize {
        defaults.string(forKey: annotationSizeKey).flatMap(StrokeSize.init(rawValue:)) ?? .medium
    }

    static func setAnnotationSize(_ size: StrokeSize, in defaults: UserDefaults) {
        defaults.set(size.rawValue, forKey: annotationSizeKey)
    }

    /// The folder may be gone, for example with the drive it is on: to save,
    /// get it from `SaveFolder.resolve`.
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
