import Foundation
import Testing

@testable import Pashari

struct LogTests {
    @Test func theLogCodeOfAnErrorLeavesOutPaths() {
        let file = URL(filePath: "/Users/someone/Secret.png")
        let captureError = CaptureError.cannotReadFile(file)
        let systemError = CocoaError(.fileReadNoSuchFile, userInfo: [
            NSFilePathErrorKey: file.path,
            NSLocalizedDescriptionKey: "No file at \(file.path)",
        ])

        // The user still sees the path in the alert.
        #expect(captureError.localizedDescription.contains(file.path))
        #expect(captureError.logCode.wholeMatch(of: /Pashari\.CaptureError \d+/) != nil)
        #expect(systemError.logCode == "NSCocoaErrorDomain 260")
    }
}
