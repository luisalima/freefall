import Foundation
import Testing
@testable import FreefallCore

@Suite struct CapturePlanTests {
    // Screen mode (the default): the whole display, with or without a target app.
    @Test func screenModeCapturesTheWholeDisplay() {
        #expect(CaptureMode.defaultMode == .screen)
        #expect(CaptureSource.choose(mode: .screen, targetApp: nil, appCapturable: false) == .display)
        #expect(CaptureSource.choose(mode: .screen, targetApp: "FixtureApp", appCapturable: true) == .display)
        #expect(CaptureSource.choose(mode: .screen, targetApp: "FixtureApp", appCapturable: false) == .display)
        #expect(!CaptureMode.screen.guardsFrames(targetApp: "FixtureApp"))
        #expect(!CaptureMode.screen.restrictsClicks(targetApp: "FixtureApp"))
    }

    // Private mode (app): only the target's windows, fail-closed.
    @Test func capturableTargetAppIsCapturedAlone() {
        #expect(CaptureSource.choose(mode: .app, targetApp: "FixtureApp", appCapturable: true) == .targetApp)
        #expect(CaptureMode.app.guardsFrames(targetApp: "FixtureApp"))
        #expect(CaptureMode.app.restrictsClicks(targetApp: "FixtureApp"))
    }

    /// The privacy rule: in Private mode a target app that cannot be
    /// captured, or no app at all, never turns into a whole-display capture.
    @Test func uncapturableTargetAppCapturesNothing() {
        #expect(CaptureSource.choose(mode: .app, targetApp: "FixtureApp", appCapturable: false) == .refuse)
        #expect(CaptureSource.choose(mode: .app, targetApp: nil, appCapturable: false) == .refuse)
        #expect(CaptureSource.choose(mode: .app, targetApp: nil, appCapturable: true) == .refuse)
        #expect(!CaptureMode.app.guardsFrames(targetApp: nil))
    }

    /// freefall-client connect: --capture wins; --target-app alone keeps Private mode so
    /// older scripts never stream the whole screen; nothing named = screen.
    @Test func clientCaptureFlagResolution() {
        #expect(CaptureMode.resolve(nil, targetApp: nil) == .screen)
        #expect(CaptureMode.resolve(nil, targetApp: "FixtureApp") == .app)
        #expect(CaptureMode.resolve("screen", targetApp: "FixtureApp") == .screen)
        #expect(CaptureMode.resolve("app", targetApp: "FixtureApp") == .app)
        #expect(CaptureMode.resolve("everything", targetApp: nil) == nil)
    }

    @Test func maskKeepsOnlyTheTargetWindowsOnThisDisplay() {
        // 1512x982 pt display at 2x, frames 1280x831 px.
        let d = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1512, heightPt: 982, scale: 2)
        let m = Mapping(shotW: 1280, shotH: 831, display: d)
        let rects = CaptureSource.maskRects(windows: [
            (x: 1052, y: 570, w: 420, h: 372),  // FixtureApp, bottom right
            (x: 1400, y: 900, w: 300, h: 300),  // partly off this display: clipped
            (x: -1600, y: 0, w: 800, h: 600),  // on a display to the left: dropped
        ], mapping: m)
        #expect(rects.count == 2)
        #expect(rects[0][0] == 890 && rects[0][1] == 482)
        #expect(rects[0][0] + rects[0][2] <= 1280 && rects[0][1] + rects[0][3] <= 831)
        #expect(rects[1][0] + rects[1][2] == 1280 && rects[1][1] + rects[1][3] == 831)
        #expect(CaptureSource.maskRects(windows: [], mapping: m).isEmpty)
    }

    @Test func capturableMatchesThePidNotTheName() {
        let target: Int32 = 501
        // A second instance of the same app has the window on screen: not ours.
        let stray = [CaptureSource.Window(pid: 777, onScreen: true, layer: 0)]
        #expect(!CaptureSource.capturable(pid: target, windows: stray))
        // Our process only has an off-screen window (another Space): not capturable.
        let offSpace = stray + [CaptureSource.Window(pid: target, onScreen: false, layer: 0)]
        #expect(!CaptureSource.capturable(pid: target, windows: offSpace))
        // Menu-bar or overlay layers do not count as the app's window.
        let overlay = [CaptureSource.Window(pid: target, onScreen: true, layer: 25)]
        #expect(!CaptureSource.capturable(pid: target, windows: overlay))
        // Searching all windows: an on-screen normal window anywhere in the list counts.
        let ok = offSpace + overlay + [CaptureSource.Window(pid: target, onScreen: true, layer: 0)]
        #expect(CaptureSource.capturable(pid: target, windows: ok))
    }

    /// Two displays side by side, the app with a window on each.
    static let displays = [(id: UInt32(1), frame: CGRect(x: 0, y: 0, width: 1512, height: 982)),
                           (id: UInt32(2), frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080))]
    static let onFirst = CaptureSource.Window(pid: 501, onScreen: true, layer: 0, id: 10, frame: CGRect(x: 100, y: 100, width: 800, height: 600))
    static let onSecond = CaptureSource.Window(pid: 501, onScreen: true, layer: 0, id: 11, frame: CGRect(x: 1800, y: 100, width: 800, height: 600))

    static func display(picked: UInt32?, _ windows: [CaptureSource.Window]) -> UInt32? {
        CaptureSource.targetDisplay(pid: 501, picked: picked, windows: windows, displays: displays)
    }

    /// A window picked on the second display shares the second display. An
    /// app from the list (nothing picked) keeps the display of its first window.
    @Test func aPickedWindowChoosesTheDisplayThatHoldsIt() {
        let both = [Self.onFirst, Self.onSecond]
        #expect(Self.display(picked: nil, both) == 1)
        #expect(Self.display(picked: 11, both) == 2)
        #expect(Self.display(picked: 10, both) == 1)
        // Both windows swapped displays since the pick: capture follows the
        // picked window, where the list's rule would take the first one's.
        var first = Self.onFirst
        first.frame.origin.x = 2000
        var picked = Self.onSecond
        picked.frame.origin.x = 300
        #expect(Self.display(picked: 11, [first, picked]) == 1)
        #expect(Self.display(picked: nil, [first, picked]) == 2)
    }

    /// The picked window cannot be used: the app list's rule (its first
    /// window), never a failed session.
    @Test func aPickedWindowThatIsGoneFallsBackToTheFirstWindow() {
        #expect(Self.display(picked: 11, [Self.onFirst]) == 1)  // closed
        var hidden = Self.onSecond
        hidden.onScreen = false  // minimised, or on another Space
        #expect(Self.display(picked: 11, [Self.onFirst, hidden]) == 1)
        var panel = Self.onSecond
        panel.layer = 3  // not a normal window
        #expect(Self.display(picked: 11, [Self.onFirst, panel]) == 1)
        var reused = Self.onSecond
        reused.pid = 777  // the id now names another process's window
        #expect(Self.display(picked: 11, [Self.onFirst, reused]) == 1)
        var off = Self.onSecond
        off.frame.origin = CGPoint(x: 9000, y: 0)  // centre on no display
        #expect(Self.display(picked: 11, [Self.onFirst, off]) == 1)
        // No window of the app on screen: nil, and capture keeps its default.
        #expect(Self.display(picked: 11, [hidden]) == nil)
        #expect(Self.display(picked: nil, []) == nil)
    }

    @Test func captureStopsWhenTheBoundProcessExitsOrItsPidIsReused() {
        let bound = ProcessIdentity(pid: 4242, startSec: 1_700_000_000, startUsec: 5)
        #expect(ProcessIdentity.stillBound(bound, current: bound))
        // The app exited: no process under that pid.
        #expect(!ProcessIdentity.stillBound(bound, current: nil))
        // Another app now owns the same pid (different start time).
        let reused = ProcessIdentity(pid: 4242, startSec: 1_700_000_900, startUsec: 1)
        #expect(!ProcessIdentity.stillBound(bound, current: reused))
    }

    @Test func cropRegionIsTheMaskedWindowsPlusPadding() {
        let d = DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1512, heightPt: 982, scale: 2)
        // FixtureApp's window: the 872x576 crop seen live.
        let one = CaptureSource.cropRegion(windows: [(x: 1052, y: 670, w: 420, h: 272)], display: d)
        #expect(one == DisplayGeometry(id: 1, x: 1044, y: 662, widthPt: 436, heightPt: 288, scale: 2))
        // Partly off the display: clipped, never larger than the display.
        let edge = CaptureSource.cropRegion(windows: [(x: 1300, y: 900, w: 400, h: 200)], display: d)
        #expect(edge == DisplayGeometry(id: 1, x: 1292, y: 892, widthPt: 220, heightPt: 90, scale: 2))
        // Two kept windows: their union. Tiny ones (under 8 pt) are ignored.
        let two = CaptureSource.cropRegion(windows: [(x: 100, y: 100, w: 200, h: 100), (x: 400, y: 300, w: 100, h: 100), (x: 0, y: 0, w: 4, h: 4)],
                                           display: d)
        #expect(two == DisplayGeometry(id: 1, x: 92, y: 92, widthPt: 416, heightPt: 316, scale: 2))
        // Nothing to crop to: nil (the capturer then keeps its current crop).
        #expect(CaptureSource.cropRegion(windows: [], display: d) == nil)
        #expect(CaptureSource.cropRegion(windows: [(x: 5000, y: 5000, w: 300, h: 300)], display: d) == nil)
    }

    /// Two windows 100 pt apart, inside a padded crop: presses in the gap or
    /// in the padding are refused; presses on a window pass.
    @Test func offWindowFindsGapAndPaddingPoints() {
        let wins: [(x: Double, y: Double, w: Double, h: Double)] = [(x: 100, y: 100, w: 200, h: 100), (x: 400, y: 100, w: 100, h: 100)]
        var held = HeldState()
        let identity = Mapping(shotW: 1000, shotH: 1000, display: DisplayGeometry(id: 1, x: 0, y: 0, widthPt: 1000, heightPt: 1000, scale: 1))
        func off(_ cmd: Command, pointer: (x: Double, y: Double) = (150, 150)) -> (x: Double, y: Double)? {
            CaptureSource.offWindow(try! EventPlanner.plan(cmd, mapping: identity, held: &held), windows: wins, pointer: pointer)
        }
        #expect(off(.click(x: 150, y: 150, button: .left, count: 1)) == nil)
        #expect(off(.click(x: 450, y: 199, button: .right, count: 2)) == nil)
        #expect(off(.click(x: 350, y: 150, button: .left, count: 1))! == (350.5, 150.5))  // gap between the windows
        #expect(off(.click(x: 96, y: 150, button: .left, count: 1))! == (96.5, 150.5))  // left padding
        #expect(off(.click(x: 300, y: 150, button: .left, count: 1))! == (300.5, 150.5))  // right edge is outside
        #expect(off(.double(x: 150, y: 204)) != nil)  // bottom padding
        #expect(off(.scroll(x: 350, y: 150, dx: 0, dy: 120)) != nil)
        #expect(off(.drag(x1: 150, y1: 150, x2: 450, y2: 150)) == nil)  // window to window
        #expect(off(.drag(x1: 150, y1: 150, x2: 350, y2: 150))! == (350.5, 150.5))  // dropped in the gap
        #expect(off(.move(x: 350, y: 150)) == nil)  // hovering presses nothing
        // A press without a point lands at the real pointer.
        held = HeldState()
        #expect(off(.holdMouse(button: .left), pointer: (350, 150)) != nil)
        held = HeldState()
        #expect(off(.holdMouse(button: .left), pointer: (450, 150)) == nil)
        // Letting go of a held button is never refused.
        #expect(off(.releaseMouse, pointer: (350, 150)) == nil)
        #expect(CaptureSource.offWindow([OSEvent(.mouseDown, x: 10, y: 10)], windows: [], pointer: (0, 0)) != nil)
    }

    /// Stacking order: only the frontmost layer-0 window under a point counts.
    @Test func offWindowRefusesPointsCoveredByAnotherApp() {
        let target = StackedWindow(x: 100, y: 100, w: 400, h: 300, isTarget: true)
        let otherOnTop = StackedWindow(x: 200, y: 150, w: 100, h: 100, isTarget: false)
        let otherBehind = StackedWindow(x: 0, y: 0, w: 1000, h: 1000, isTarget: false)
        func off(_ x: Double, _ y: Double, _ stack: [StackedWindow], pointer: (x: Double, y: Double) = (0, 0),
                 kind: OSEvent.Kind = .mouseDown) -> Bool {
            CaptureSource.offWindow([OSEvent(kind, x: x, y: y)], stack: stack, pointer: pointer) != nil
        }
        let stack = [otherOnTop, target, otherBehind]  // front to back
        #expect(off(250, 200, stack))  // on the target's rect, but covered
        #expect(off(200, 150, stack))  // covered window's top-left corner
        #expect(!off(150, 200, stack))  // visible part of the target
        #expect(!off(300, 250, stack))  // just past the covering window
        #expect(off(50, 50, stack))  // only the app behind is there
        #expect(off(250, 200, stack, kind: .scroll))
        #expect(off(250, 200, stack, kind: .mouseUp))
        // Order matters: the same windows with the target in front pass.
        #expect(!off(250, 200, [target, otherOnTop, otherBehind]))
        // A press without a point is checked at the pointer.
        #expect(CaptureSource.offWindow([OSEvent(.mouseDown)], stack: stack, pointer: (250, 200)) != nil)
        #expect(CaptureSource.offWindow([OSEvent(.mouseDown)], stack: stack, pointer: (150, 200)) == nil)
        // A release without a point is never refused.
        #expect(CaptureSource.offWindow([OSEvent(.mouseUp)], stack: stack, pointer: (250, 200)) == nil)
        // A drag ending on the covered part is refused before anything is posted.
        #expect(CaptureSource.offWindow([OSEvent(.mouseDown, x: 150, y: 200), OSEvent(.mouseUp, x: 250, y: 200)],
                                        stack: stack, pointer: (0, 0))! == (250, 200))
    }

    /// A frame cropped to the target's windows (the region is a display-like
    /// geometry): the mask is in the crop's own pixels, and anything outside
    /// the crop, such as another window of the app, is dropped.
    @Test func maskWorksOnAFrameCroppedToTheApp() {
        // Window 420x272 pt at (1052, 670); crop = window + 8 pt, 2x => 872x576 px.
        let crop = DisplayGeometry(id: 1, x: 1044, y: 662, widthPt: 436, heightPt: 288, scale: 2)
        let m = Mapping(shotW: 872, shotH: 576, display: crop)
        let rects = CaptureSource.maskRects(windows: [
            (x: 1052, y: 670, w: 420, h: 272),  // the window: 8 pt (16 px) in from each crop edge
            (x: 100, y: 100, w: 300, h: 200),  // another window far outside the crop: dropped
        ], mapping: m)
        #expect(rects == [[16, 16, 840, 544]])
        // Every mask rect stays inside the cropped frame.
        for r in rects { #expect(r[0] >= 0 && r[1] >= 0 && r[0] + r[2] <= 872 && r[1] + r[3] <= 576) }
    }
}
