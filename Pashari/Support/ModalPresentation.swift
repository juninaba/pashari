import AppKit

enum ModalPresentation {
    @discardableResult
    static func run(_ present: () -> NSApplication.ModalResponse) -> NSApplication.ModalResponse {
        OverlayPanel.cancelSelection()
        RecordingControlPanel.interruptRecording()
        NSApp.activate()
        return present()
    }
}
