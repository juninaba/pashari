import Foundation

/// The steps of the first launch guide, in order.
enum FirstLaunchStep: String, CaseIterable {
    case permission
    case shortcuts
    case capture
}

/// How far the user has come in the first launch guide. It is saved, because
/// the permission may only count once Pashari has been opened again.
struct FirstLaunchProgress {
    private static let key = "firstLaunchGuide"
    private static let finished = "finished"
    /// Every version so far has saved its default shortcuts the first time
    /// it ran, and a shortcut the user clears stays saved as cleared. So
    /// this is there for everyone who has opened Pashari before, also
    /// before there was a guide. The Screen Recording permission would not
    /// tell: it can go missing with an update.
    private static let savedSinceTheFirstVersion = "KeyboardShortcuts_captureArea"

    private let defaults: UserDefaults

    /// Has to come before anything uses the shortcuts, which saves them.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Self.key) == nil {
            let hasRunBefore = defaults.object(forKey: Self.savedSinceTheFirstVersion) != nil
            defaults.set(hasRunBefore ? Self.finished : FirstLaunchStep.permission.rawValue, forKey: Self.key)
        }
    }

    /// Where the guide goes on, or nil when there is nothing left to show.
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
