import AppKit
import Testing

@testable import Pashari

@MainActor
struct LostNoticeTimingTests {
    private let start = ContinuousClock.now

    private func at(_ milliseconds: Int) -> ContinuousClock.Instant {
        start + .milliseconds(milliseconds)
    }

    @Test func itAppearsOnceTheContentHasBeenLostForAMoment() {
        var timing = LostNoticeTiming()

        timing.update(isLost: true, at: at(0))
        #expect(!timing.isShown)
        #expect(timing.nextChange == at(200))

        timing.advance(to: at(199))
        #expect(!timing.isShown)
        timing.advance(to: at(200))
        #expect(timing.isShown)
        #expect(timing.nextChange == nil)
    }

    @Test func aMomentaryLossIsNeverShown() {
        var timing = LostNoticeTiming()

        timing.update(isLost: true, at: at(0))
        timing.update(isLost: false, at: at(150))
        #expect(timing.nextChange == nil)

        timing.update(isLost: true, at: at(160))
        #expect(timing.nextChange == at(360))
    }

    @Test func moreReportsOfTheSameLossDoNotPutItOff() {
        var timing = LostNoticeTiming()

        timing.update(isLost: true, at: at(0))
        timing.update(isLost: true, at: at(150))
        #expect(timing.nextChange == at(200))
        timing.update(isLost: true, at: at(210))
        #expect(timing.isShown)
    }

    @Test func itGoesAtOnceWhenTheContentIsFound() {
        var timing = LostNoticeTiming()
        timing.update(isLost: true, at: at(0))
        timing.advance(to: at(200))

        timing.update(isLost: false, at: at(900))

        #expect(!timing.isShown)
        #expect(timing.nextChange == nil)
    }

    @Test func itStaysLongEnoughToBeReadWithoutFlashing() {
        var timing = LostNoticeTiming()
        timing.update(isLost: true, at: at(0))
        timing.advance(to: at(200))

        timing.update(isLost: false, at: at(220))
        #expect(timing.isShown)
        #expect(timing.nextChange == at(700))

        timing.advance(to: at(700))
        #expect(!timing.isShown)
    }

    @Test func itStaysWhenTheContentIsLostAgainBeforeItGoes() {
        var timing = LostNoticeTiming()
        timing.update(isLost: true, at: at(0))
        timing.advance(to: at(200))

        timing.update(isLost: false, at: at(300))
        timing.update(isLost: true, at: at(400))
        timing.advance(to: at(700))

        #expect(timing.isShown)
        #expect(timing.nextChange == nil)
    }
}

@MainActor
struct LostNoticeTests {
    private let bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
    private let labelSize = CGSize(width: 180, height: 30)

    @Test func itShowsAndHidesTheNoticeAndTellsVoiceOverOnceEach() async throws {
        let view = LostNoticeView(frame: bounds, area: CGRect(x: 200, y: 100, width: 600, height: 500), topInset: 0)
        var announcements: [String] = []
        let notice = LostNotice(view: view, announce: { announcements.append($0) })
        #expect(view.isHidden)

        notice.update(isLost: true)
        #expect(!view.isShown)
        try await wait(until: view.isShown)
        #expect(!view.isHidden)
        notice.update(isLost: true)
        #expect(announcements == [String(localized: "Scroll back a little, then more slowly")])

        notice.update(isLost: false)
        try await wait(until: view.isHidden)
        #expect(!view.isShown)
        #expect(announcements.count == 2)
        #expect(announcements.last == String(localized: "Scroll to capture more"))
    }

    @Test func itDoesNotAppearAfterTheCaptureHasEnded() async throws {
        let view = LostNoticeView(frame: bounds, area: CGRect(x: 200, y: 100, width: 600, height: 500), topInset: 0)
        let notice = LostNotice(view: view, announce: { _ in Issue.record("Nothing should be announced") })

        notice.update(isLost: true)
        notice.stop()
        try await Task.sleep(for: LostNoticeTiming.delay * 2)

        #expect(!view.isShown)
    }

    @Test func theBorderLiesAroundTheAreaAndStaysOnTheScreen() {
        let inTheMiddle = LostNoticeView.borderFrame(
            around: CGRect(x: 200, y: 100, width: 300, height: 200),
            in: bounds
        )
        #expect(inTheMiddle == CGRect(x: 196, y: 96, width: 308, height: 208))
        #expect(LostNoticeView.borderFrame(around: bounds, in: bounds) == bounds)
    }

    @Test func theLabelGoesInsideTheAreaAtTheTop() {
        let area = CGRect(x: 200, y: 100, width: 600, height: 500)
        #expect(labelFrame(for: area) == CGRect(x: 410, y: 112, width: 180, height: 30))
    }

    @Test func theLabelStaysClearOfTheCameraHousing() {
        let frame = LostNoticeView.labelFrame(
            ofSize: labelSize,
            for: bounds,
            in: CGRect(x: 0, y: 38, width: 1000, height: 762),
            avoiding: nil
        )
        #expect(frame.minY == 50)
    }

    @Test(arguments: [
        CGRect(x: 400, y: 200, width: 120, height: 400),
        CGRect(x: 200, y: 200, width: 600, height: 60),
    ])
    func theLabelLeavesASmallAreaFree(_ area: CGRect) {
        let frame = labelFrame(for: area)
        #expect(frame.maxY == area.minY - 12)
        #expect(frame.midX == area.midX)
    }

    @Test func theLabelOfASmallAreaStaysOnTheScreen() {
        let atTheTop = CGRect(x: 0, y: 10, width: 100, height: 300)
        #expect(labelFrame(for: atTheTop) == CGRect(x: 12, y: 322, width: 180, height: 30))

        let asTallAsTheScreen = CGRect(x: 900, y: 0, width: 100, height: 800)
        #expect(labelFrame(for: asTallAsTheScreen) == CGRect(x: 808, y: 12, width: 180, height: 30))
    }

    @Test func theLabelAvoidsTheBar() {
        let area = CGRect(x: 400, y: 300, width: 120, height: 200)
        let barOverIt = CGRect(x: 260, y: 130, width: 400, height: 158)
        #expect(labelFrame(for: area, avoiding: barOverIt).minY == area.maxY + 12)
    }

    @Test(arguments: [
        // A short area at the bottom of the screen, with the bar over it.
        (CGRect(x: 400, y: 780, width: 120, height: 20), CGRect(x: 260, y: 610, width: 400, height: 158)),
        // The whole screen, with the bar moved to where the label would be.
        (CGRect(x: 0, y: 0, width: 1000, height: 800), CGRect(x: 300, y: 5, width: 400, height: 158)),
    ])
    func theLabelStaysInSightWhereverTheBarIs(area: CGRect, bar: CGRect) {
        let frame = labelFrame(for: area, avoiding: bar)
        #expect(bounds.contains(frame))
        #expect(!frame.intersects(bar))
    }

    @Test(arguments: [
        (CGRect(x: 400, y: 300, width: 40, height: 200), CGRect(x: 452, y: 250, width: 100, height: 360)),
        (CGRect(x: 400, y: 300, width: 40, height: 200), CGRect(x: 288, y: 250, width: 100, height: 360)),
        (CGRect(x: 0, y: 300, width: 40, height: 200), CGRect(x: 52, y: 250, width: 100, height: 360)),
        (CGRect(x: 960, y: 0, width: 40, height: 800), CGRect(x: 848, y: 12, width: 100, height: 776)),
    ])
    func theLabelStaysClearOfTheOverview(area: CGRect, overview: CGRect) {
        let bar = CGRect(x: min(max(area.midX - 200, 12), 588), y: area.maxY + 12, width: 400, height: 44)
        let frame = LostNoticeView.labelFrame(
            ofSize: labelSize,
            for: area,
            in: bounds,
            avoiding: bar,
            beside: overview
        )
        #expect(bounds.contains(frame))
        #expect(!frame.intersects(overview))
        #expect(!frame.intersects(bar))
    }

    @Test func theNoticeTellsWhenItComesAndGoes() async throws {
        let view = LostNoticeView(frame: bounds, area: CGRect(x: 200, y: 100, width: 600, height: 500), topInset: 0)
        let notice = LostNotice(view: view, announce: { _ in })
        var changes: [Bool] = []
        notice.onChange = { changes.append($0) }

        notice.update(isLost: true)
        try await wait(until: changes == [true])
        notice.update(isLost: false)
        try await wait(until: changes == [true, false])
    }

    @Test func theLabelMakesWayWhenTheBarIsMovedOverIt() {
        func makeWindow(_ frame: CGRect) -> NSWindow {
            let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            return window
        }
        let overlay = makeWindow(bounds)
        let view = LostNoticeView(frame: bounds, area: bounds, topInset: 0)
        overlay.contentView = view
        let bar = makeWindow(CGRect(x: 300, y: 12, width: 400, height: 158))
        view.bar = bar
        view.show()
        #expect(view.labelFrame.minY == 12)

        bar.setFrameOrigin(CGPoint(x: 300, y: 800 - 5 - 158))

        #expect(view.labelFrame.minY == 175)
        withExtendedLifetime(overlay) {}
    }

    private func labelFrame(for area: CGRect, avoiding bar: CGRect? = nil) -> CGRect {
        LostNoticeView.labelFrame(ofSize: labelSize, for: area, in: bounds, avoiding: bar)
    }

    private func wait(until condition: @autoclosure () -> Bool) async throws {
        for _ in 0..<250 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("The notice did not change")
    }
}
