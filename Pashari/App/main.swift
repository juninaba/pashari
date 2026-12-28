import AppKit

let app = NSApplication.shared
// The tests run inside this app, and must neither open the guide nor save that
// it was shown.
let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
let delegate = AppDelegate(firstLaunchGuide: isRunningTests ? nil : FirstLaunchGuideController())

// `NSApplication.delegate` is a weak reference. The `delegate` constant above
// is what keeps the object alive for the lifetime of the process.
app.delegate = delegate

// Menu bar app: no Dock icon, and its main menu is never shown (see MainMenu).
// Info.plist says the same with LSUIElement; setting it here as well covers
// running the bare executable.
app.setActivationPolicy(.accessory)

app.run()
