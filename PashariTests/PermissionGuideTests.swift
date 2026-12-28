import AppKit
import Testing

@testable import Pashari

@MainActor
struct PermissionGuideTests {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
    private let cardSize = CGSize(width: 460, height: 95)

    // MARK: - Layout

    private func layout(settings: CGRect) -> PermissionGuideLayout {
        PermissionGuideLayout(cardSize: cardSize, settingsFrame: settings, visibleFrame: screen)
    }

    @Test func theCardGoesAboveTheWindowWithTheArrowDownIntoTheUpperList() throws {
        let settings = CGRect(x: 300, y: 100, width: 720, height: 600)
        let layout = layout(settings: settings)

        #expect(layout.cardFrame.minY > settings.maxY)
        #expect(layout.cardFrame.maxX == settings.maxX)
        let arrow = try #require(layout.arrowFrame)
        #expect(arrow.maxY == layout.cardFrame.minY)
        #expect(settings.contains(CGPoint(x: arrow.midX, y: arrow.minY)))
    }

    /// The lower list is for audio only, so no arrow may point into it.
    @Test func belowAWindowAtTheTopOfTheScreenTheCardHasNoArrow() {
        let settings = CGRect(x: 300, y: 250, width: 720, height: 600)
        let layout = layout(settings: settings)

        #expect(layout.cardFrame.maxY < settings.minY)
        #expect(layout.arrowFrame == nil)
    }

    @Test(arguments: [
        CGRect(x: 300, y: 0, width: 720, height: 875),
        CGRect(x: 1200, y: 300, width: 720, height: 500),
        CGRect(x: -600, y: 300, width: 720, height: 500),
    ])
    func theCardStaysOnTheScreen(settings: CGRect) {
        #expect(screen.contains(layout(settings: settings).cardFrame))
    }

    @Test(arguments: [CGFloat(1200), -600])
    func aCardPushedAsideByTheEdgeOfTheScreenHasNoArrow(x: CGFloat) {
        let layout = layout(settings: CGRect(x: x, y: 100, width: 720, height: 500))
        #expect(layout.arrowFrame == nil)
    }

    // MARK: - Style

    @Test(arguments: [(14, 0), (26, 7), (27, 0), (27, 2)])
    func theIconIsDraggedUpToMacOS27_2(major: Int, minor: Int) {
        let version = OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
        #expect(PermissionGuideStyle(systemVersion: version) == .dragIcon)
    }

    @Test(arguments: [(27, 3), (27, 4), (28, 0)])
    func theAddButtonIsUsedFromMacOS27_3(major: Int, minor: Int) {
        let version = OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
        #expect(PermissionGuideStyle(systemVersion: version) == .addButton)
    }

    // MARK: - Finding the window

    @Test func theLargestOrdinaryWindowOfSystemSettingsCounts() {
        func window(pid: pid_t, layer: Int = 0, width: CGFloat, height: CGFloat) -> [CFString: Any] {
            [
                kCGWindowOwnerPID: pid,
                kCGWindowLayer: layer,
                kCGWindowAlpha: 1.0,
                kCGWindowBounds: CGRect(x: 10, y: 20, width: width, height: height).dictionaryRepresentation,
            ]
        }
        let windows = [
            window(pid: 7, width: 1400, height: 800),
            window(pid: 5, layer: 25, width: 1400, height: 800),
            window(pid: 5, width: 260, height: 300),
            window(pid: 5, width: 720, height: 600),
            window(pid: 5, width: 400, height: 300),
        ]

        #expect(SystemSettingsWindow.mainWindowFrame(in: windows, ownedBy: [5])?.width == 720)
        #expect(SystemSettingsWindow.mainWindowFrame(in: windows, ownedBy: [9]) == nil)
    }

    // MARK: - Following the window

    private final class FakeSystem {
        var frame: CGRect?
        var isRunning = true
        var isFrontmost = true
        var isGranted = false
        var now = ContinuousClock.now
        var openings = 0
        lazy var controller = PermissionGuideController(
            environment: .init(
                openSettings: { [unowned self] in openings += 1 },
                settingsFrame: { [unowned self] in frame },
                isSettingsRunning: { [unowned self] in isRunning },
                isSettingsFrontmost: { [unowned self] in isFrontmost },
                isGranted: { [unowned self] in isGranted },
                now: { [unowned self] in now }
            ),
            style: .dragIcon
        )
    }

    private let settings = CGRect(x: 300, y: 250, width: 720, height: 500)

    @Test func theGuideFollowsTheWindowAndHidesBehindOtherApps() throws {
        let visibleFrame = try #require(NSScreen.screens.first).visibleFrame
        // Leaves room to move without the edge of the screen in the way.
        let settings = CGRect(x: visibleFrame.minX + 50, y: visibleFrame.minY + 50, width: visibleFrame.width - 100, height: 300)
        let system = FakeSystem()
        let guide = system.controller
        defer { guide.close() }
        guide.prepare()

        guide.update()
        #expect(guide.isActive && !guide.isVisible)

        system.frame = settings
        guide.update()
        #expect(guide.isVisible)
        let first = try #require(guide.cardFrame)

        system.frame = settings.offsetBy(dx: -40, dy: 0)
        guide.update()
        #expect(guide.cardFrame == first.offsetBy(dx: -40, dy: 0))

        system.isFrontmost = false
        guide.update()
        #expect(guide.isActive && !guide.isVisible)

        system.isFrontmost = true
        guide.update()
        #expect(guide.isVisible)
    }

    /// Beside macOS's own prompt, which offers to open them too.
    @Test func theGuideCanWaitForSystemSettingsWithoutOpeningIt() {
        let system = FakeSystem()
        let guide = system.controller
        defer { guide.close() }
        system.isFrontmost = false

        guide.show(openingSettings: false)
        guide.update()
        #expect(guide.isActive && !guide.isVisible)
        #expect(system.openings == 0)

        system.isFrontmost = true
        system.frame = settings
        guide.update()
        #expect(guide.isVisible)

        guide.show()
        #expect(system.openings == 1)
    }

    @Test func theGuideEndsOnceThePermissionIsThere() {
        let system = FakeSystem()
        system.frame = settings
        system.controller.prepare()
        system.controller.update()

        system.isGranted = true
        system.now += .seconds(1)
        system.controller.update()
        #expect(!system.controller.isActive)
    }

    @Test func theGuideEndsWithSystemSettings() {
        let system = FakeSystem()
        system.frame = settings
        system.controller.prepare()
        system.controller.update()

        system.frame = nil
        system.controller.update()
        #expect(system.controller.isActive, "only minimised, or on another Space")

        system.isRunning = false
        system.controller.update()
        #expect(!system.controller.isActive)
    }

    /// Also when System Settings is back in front by then, as after sleep.
    @Test(arguments: [false, true])
    func theGuideEndsAfterStayingHiddenForLong(isBackInFront: Bool) {
        let system = FakeSystem()
        system.frame = settings
        system.isFrontmost = false
        system.controller.prepare()
        system.controller.update()
        #expect(system.controller.isActive && !system.controller.isVisible)

        system.isFrontmost = isBackInFront
        system.now += .seconds(121)
        system.controller.update()
        #expect(!system.controller.isActive)
    }
}
