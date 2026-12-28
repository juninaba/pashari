import Testing

@testable import Pashari

@MainActor
struct ScreenRecordingPermissionTests {
    private final class FakeSystem {
        var isGranted = false
        var grantsOnRequest = false
        var requests = 0
        var waits = 0
        var instructionsShown = 0
        var hasAsked = false

        func attempt() -> Bool {
            ScreenRecordingPermission.ensureGranted(
                isGranted: { self.isGranted },
                request: {
                    self.requests += 1
                    return self.grantsOnRequest
                },
                waitForSettings: { self.waits += 1 },
                showInstructions: { self.instructionsShown += 1 },
                hasAsked: &hasAsked
            )
        }
    }

    @Test func nothingIsAskedWhenThePermissionIsThere() {
        let system = FakeSystem()
        system.isGranted = true

        #expect(system.attempt())
        #expect(system.requests == 0)
        #expect(system.waits == 0)
        #expect(system.instructionsShown == 0)
    }

    @Test func theFirstRefusalIsLeftToThePromptOfMacOS() {
        let system = FakeSystem()

        #expect(!system.attempt())
        #expect(system.requests == 1)
        // The guide waits for System Settings instead of opening it beside
        // the prompt.
        #expect(system.waits == 1)
        #expect(system.instructionsShown == 0)
    }

    @Test func everyLaterRefusalAsksAgainAndExplains() {
        let system = FakeSystem()
        _ = system.attempt()

        #expect(!system.attempt())
        #expect(!system.attempt())
        // Asking again puts Pashari back in the list in System Settings,
        // should its entry have been removed since the first attempt.
        #expect(system.requests == 3)
        #expect(system.instructionsShown == 2)
        #expect(system.waits == 1)
    }

    @Test func aRequestThatIsGrantedNeedsNoExplanation() {
        let system = FakeSystem()
        _ = system.attempt()
        system.grantsOnRequest = true

        #expect(system.attempt())
        #expect(system.instructionsShown == 0)
    }
}
