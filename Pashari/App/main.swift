import AppKit

let app = NSApplication.shared
let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
let delegate = AppDelegate(firstLaunchGuide: isRunningTests ? nil : FirstLaunchGuideController())

app.delegate = delegate

app.setActivationPolicy(.accessory)

app.run()
