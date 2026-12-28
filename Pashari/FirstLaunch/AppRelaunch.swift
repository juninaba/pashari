import AppKit

enum AppRelaunch {
    private static var isWanted = false

    static func quitAndReopen() {
        isWanted = true
        NSApp.terminate(nil)
        // Only reached if the user cancels quitting.
        isWanted = false
    }

    static func reopenIfWanted() {
        guard isWanted else { return }
        // A second Pashari would share the shortcuts, so wait until this one is gone.
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = [
            "-c", #"while /bin/kill -0 "$0" 2>/dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open "$1""#,
            String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath,
        ]
        do {
            try helper.run()
        } catch {
            Log.app.error("Pashari could not be opened again")
        }
    }
}
