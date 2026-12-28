import Foundation

enum FirstLaunchStep: String, CaseIterable {
    case permission
    case shortcuts
    case capture
}

struct FirstLaunchProgress {
    private static let key = "firstLaunchGuide"
    private static let finished = "finished"
    /// Every version saves this on its first launch, so it marks existing users.
    /// Read it before Hotkeys registers, which saves it too.
    private static let savedSinceTheFirstVersion = "KeyboardShortcuts_captureArea"

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.key) == nil {
            let hasRunBefore = defaults.object(forKey: Self.savedSinceTheFirstVersion) != nil
            defaults.set(hasRunBefore ? Self.finished : FirstLaunchStep.permission.rawValue, forKey: Self.key)
        }
    }

    var step: FirstLaunchStep? {
        defaults.string(forKey: Self.key).flatMap(FirstLaunchStep.init(rawValue:))
    }

    func save(_ step: FirstLaunchStep) {
        defaults.set(step.rawValue, forKey: Self.key)
    }

    func finish() {
        defaults.set(Self.finished, forKey: Self.key)
    }
}
