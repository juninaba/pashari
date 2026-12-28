import AppKit

let app = NSApplication.shared
// The tests run inside this app, and must neither open the guide nor save that
// it was shown.
let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
let delegate = AppDelegate(firstLaunchGuide: isRunningTests ? nil : FirstLaunchGuideController())

app.delegate = delegate

app.setActivationPolicy(.accessory)

app.run()
