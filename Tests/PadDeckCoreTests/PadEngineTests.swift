import XCTest
@testable import PadDeckCore

final class PadEngineTests: XCTestCase {
    private var e = PadEngine(config: .default)
    private var t = 100.0

    private let center = Point(0.5, 0.4), left = Point(0.05, 0.4), right = Point(0.95, 0.4)
    private let button0 = Point(0.1, 0.9), button1 = Point(0.5, 0.9)

    override func setUp() { e = PadEngine(config: .default); t = 100 }

    @discardableResult private func send(_ i: Input, after dt: Double = 0.01) -> [Effect] {
        t += dt
        return e.handle(i, at: t)
    }
    @discardableResult private func touch(_ p: Point..., after dt: Double = 0.01) -> [Effect] {
        send(.frame(p.enumerated().map { Contact(id: $0.offset + 1, p: $0.element) }), after: dt)
    }
    @discardableResult private func lift(after dt: Double = 0.01) -> [Effect] { send(.frame([]), after: dt) }
    private func arm(tap: Bool = false) { send(.activationDown(tapToClick: tap)) }
    private func mouse(_ m: MouseEvent, after dt: Double = 0.01) -> Verdict {
        t += dt
        return e.mouse(m, at: t)
    }
    private func runs(_ fx: [Effect]) -> [Action] { fx.compactMap { if case .run(let a) = $0 { a } else { nil } } }
    private func steps(_ fx: [Effect]) -> Int { fx.reduce(0) { if case .sliderStep(_, let n) = $1 { $0 + n } else { $0 } } }
    private func hasShape(_ fx: [Effect]) -> Bool { fx.contains { if case .shape = $0 { true } else { false } } }

    // MARK: zones

    func testZones() {
        let c = Config.default
        func z(_ x: Double, _ y: Double) -> Zone { PadEngine.zone(at: Point(x, y), config: c) }
        XCTAssertEqual(z(0.119, 0.5), .left)
        XCTAssertEqual(z(0.121, 0.5), .center)
        XCTAssertEqual(z(0.879, 0.5), .center)
        XCTAssertEqual(z(0.881, 0.5), .right)
        XCTAssertEqual(z(0.5, 0.799), .center)
        XCTAssertEqual(z(0.5, 0.801), .button(1))
        // corners belong to the buttons
        XCTAssertEqual(z(0, 1), .button(0))
        XCTAssertEqual(z(1, 1), .button(2))
        XCTAssertEqual(z(0, 0), .left)
        XCTAssertEqual(z(1, 0), .right)
        XCTAssertEqual(z(0.332, 0.9), .button(0))
        XCTAssertEqual(z(0.334, 0.9), .button(1))
    }

    func testNoneSliderIsCenter() {
        var c = Config.default
        c.left.kind = .none
        XCTAssertEqual(PadEngine.zone(at: left, config: c), .center)
        XCTAssertEqual(PadEngine.zone(at: right, config: c), .right)
    }

    // MARK: activation

    func testInactiveIgnoresEverything() {
        XCTAssertEqual(touch(button0), [])
        XCTAssertEqual(lift(), [])
        XCTAssertFalse(e.wantsFreeze)
        XCTAssertEqual(mouse(.moved), .pass)
        XCTAssertEqual(mouse(.down(0)), .pass)
        XCTAssertEqual(mouse(.up(0)), .pass)
    }

    func testActivateAndRelease() {
        let on = send(.activationDown(tapToClick: false))
        XCTAssertTrue(on.contains(.syncPointer) && on.contains(.showHUD))
        XCTAssertTrue(e.wantsFreeze)
        XCTAssertEqual(mouse(.moved), .consume)
        XCTAssertEqual(send(.activationDown(tapToClick: false)), [])
        let off = send(.activationUp)
        XCTAssertTrue(off.contains(.syncPointer) && off.contains(.hideHUD))
        XCTAssertFalse(e.wantsFreeze)
        XCTAssertEqual(mouse(.moved), .pass)
    }

    func testFingerAlreadyDownAtActivation() {
        touch(button0)
        arm()
        XCTAssertEqual(e.phase, .passthrough)
        XCTAssertFalse(e.wantsFreeze)
        XCTAssertEqual(runs(touch(button0) + lift()), [])
        XCTAssertEqual(e.phase, .ready)
        XCTAssertTrue(e.wantsFreeze)
    }

    func testReleaseCancelsTouch() {
        arm(); touch(button0)
        XCTAssertEqual(runs(send(.activationUp) + lift()), [])
        arm(); touch(button0)
        XCTAssertEqual(runs(send(.reset) + lift()), [])
        XCTAssertEqual(e.phase, .inactive)
    }

    func testOtherKeySuspendsUntilRelease() {
        arm(); touch(button0)
        let fx = send(.otherKeyDown)
        XCTAssertTrue(fx.contains(.hideHUD) && fx.contains(.syncPointer))
        XCTAssertEqual(e.phase, .suspended)
        XCTAssertFalse(e.wantsFreeze)
        XCTAssertEqual(runs(lift() + touch(button0) + lift()), [])
        XCTAssertEqual(mouse(.down(0)), .pass)
        XCTAssertEqual(send(.activationDown(tapToClick: false)), [])
        send(.activationUp); arm()
        XCTAssertEqual(e.phase, .ready)
    }

    func testOtherKeyWhileInactiveDoesNothing() {
        XCTAssertEqual(send(.otherKeyDown), [])
        XCTAssertEqual(e.phase, .inactive)
    }

    // MARK: sliders

    func testSliderDoesNotJumpAndAccumulates() {
        arm()
        XCTAssertEqual(steps(touch(right)), 0)
        // 1 mm: under the slop, nothing happens
        XCTAssertEqual(touch(Point(0.95, 0.4 + 1 / 76.8)), [])
        // crossing the slop starts the slider but does not step
        let start = touch(Point(0.95, 0.43))
        XCTAssertTrue(start.contains(.sliderBegin(.right)))
        XCTAssertEqual(steps(start), 0)
        // 32 steps per full height, delivered in fractions
        var total = 0
        for i in 1...100 { total += steps(touch(Point(0.95, 0.43 + 0.25 * Double(i) / 100 + 1e-9))) }
        XCTAssertEqual(total, 8)
        total = 0
        for i in 1...100 { total += steps(touch(Point(0.95, 0.68 - 0.25 * Double(i) / 100 - 1e-9))) }
        XCTAssertEqual(total, -8)
    }

    func testSliderSensitivity() {
        var c = Config.default
        c.left.sensitivity = 2
        e = PadEngine(config: c)
        arm(); touch(left); touch(Point(0.05, 0.45))
        XCTAssertEqual(steps(touch(Point(0.05, 0.5751))), 8)
    }

    func testZoneIsFixedAtTouchdown() {
        arm(); touch(left); touch(Point(0.05, 0.5))
        XCTAssertGreaterThan(steps(touch(Point(0.5, 0.7))), 0)
        XCTAssertGreaterThan(steps(touch(Point(0.5, 0.95))), 0)
        let fx = lift()
        XCTAssertEqual(runs(fx), [])
        XCTAssertFalse(hasShape(fx))
    }

    // MARK: buttons

    func testButtonRunsOnLift() {
        arm()
        XCTAssertEqual(touch(button1), [.highlight(.button(1))])
        let fx = lift()
        XCTAssertEqual(runs(fx), [.media(.playPause)])
        XCTAssertTrue(fx.contains(.highlight(nil)))
        XCTAssertEqual(runs(lift()), [])
    }

    func testButtonSlideOffAndBack() {
        arm(); touch(button0)
        XCTAssertEqual(touch(button1), [.highlight(nil)])
        XCTAssertEqual(runs(lift()), [])
        touch(button0); touch(center)
        XCTAssertEqual(touch(button0), [.highlight(.button(0))])
        XCTAssertEqual(runs(lift()), [.media(.previous)])
    }

    func testPhysicalClickOnButtonRunsOnce() {
        arm(); touch(button0)
        XCTAssertEqual(mouse(.down(0)), .consume)
        XCTAssertEqual(mouse(.dragged(0)), .consume)
        XCTAssertEqual(mouse(.up(0)), .consume)
        XCTAssertEqual(runs(lift()), [.media(.previous)])
    }

    func testClickOnSliderIsConsumed() {
        arm(); touch(left)
        XCTAssertEqual(mouse(.down(0)), .consume)
        XCTAssertEqual(mouse(.up(0)), .consume)
    }

    // MARK: strokes

    func testStrokeEmitsShape() {
        arm(); touch(center)
        for i in 1...10 { touch(Point(0.5 + 0.02 * Double(i), 0.4)) }
        let fx = lift()
        guard case .shape(let pts, let d)? = fx.first(where: { if case .shape = $0 { true } else { false } })
        else { return XCTFail("no shape") }
        XCTAssertEqual(pts.count, 11)
        XCTAssertEqual(d, 0.11, accuracy: 0.001)
        XCTAssertEqual(e.phase, .ready)
    }

    func testStrokeIntoButtonRowStaysAStroke() {
        arm(); touch(center); touch(button1)
        let fx = lift()
        XCTAssertTrue(hasShape(fx))
        XCTAssertEqual(runs(fx), [])
    }

    func testCenterTapIsNotAShape() {
        arm(); touch(center)
        XCTAssertFalse(hasShape(lift()))
    }

    func testCenterClickPassesAndDiscardsStroke() {
        arm(); touch(center)
        XCTAssertEqual(mouse(.down(0)), .pass)
        XCTAssertEqual(e.phase, .spent)
        touch(Point(0.7, 0.4))
        XCTAssertEqual(mouse(.dragged(0)), .consume, "drag of a passed click is dropped while frozen")
        XCTAssertEqual(mouse(.up(0)), .pass)
        XCTAssertFalse(hasShape(lift()))
        XCTAssertEqual(e.phase, .ready)
    }

    func testClickDuringMovingStrokeIsConsumed() {
        arm(); touch(center); touch(Point(0.7, 0.4))
        XCTAssertEqual(mouse(.down(0)), .consume)
        XCTAssertEqual(mouse(.up(0)), .consume)
        XCTAssertTrue(hasShape(lift()))
    }

    // MARK: several fingers

    func testSecondFingerCancelsEveryGesture() {
        for start in [button0, left, center] {
            setUp(); arm(); touch(start)
            XCTAssertTrue(touch(start, Point(0.6, 0.5)).contains(.syncPointer))
            XCTAssertEqual(e.phase, .passthrough)
            XCTAssertFalse(e.wantsFreeze)
            for m in [MouseEvent.moved, .down(0), .dragged(0), .up(0), .down(1), .up(1)] { XCTAssertEqual(mouse(m), .pass) }
            // one finger left: still passing through
            let rest = touch(start) + touch(Point(0.5, 0.95))
            XCTAssertEqual(rest, [])
            let fx = lift()
            XCTAssertEqual(runs(fx), []); XCTAssertFalse(hasShape(fx))
            XCTAssertEqual(e.phase, .ready)
        }
    }

    func testTwoFingersAtOnce() {
        arm(); touch(button0, button1)
        XCTAssertEqual(e.phase, .passthrough)
    }

    func testChangedContactIDRunsNothing() {
        arm(); touch(button0)
        XCTAssertEqual(runs(send(.frame([Contact(id: 9, p: button1)]))), [])
        XCTAssertEqual(runs(lift()), [.media(.playPause)])
    }

    // MARK: matched mouse pairs

    func testUpFollowsDownAcrossDisarm() {
        arm(); touch(button0)
        XCTAssertEqual(mouse(.down(0)), .consume)
        send(.activationUp)
        XCTAssertEqual(mouse(.dragged(0)), .consume)
        XCTAssertEqual(mouse(.up(0)), .consume)
        XCTAssertEqual(mouse(.up(0)), .pass)
    }

    func testUpFollowsDownAcrossSecondFinger() {
        arm(); touch(button0)
        XCTAssertEqual(mouse(.down(0)), .consume)
        touch(button0, center)
        XCTAssertEqual(mouse(.up(0)), .consume)
    }

    func testPassedDownBeforeArmingGetsItsUp() {
        XCTAssertEqual(mouse(.down(0)), .pass)
        arm()
        XCTAssertEqual(mouse(.up(0)), .pass)
    }

    // MARK: tap-to-click arriving after the lift

    func testLateTapOnButtonIsConsumed() {
        arm(tap: true); touch(button0)
        XCTAssertEqual(runs(lift(after: 0.1)).count, 1)
        XCTAssertEqual(mouse(.down(0), after: 0.1), .consume)
        XCTAssertEqual(mouse(.up(0)), .consume)
        XCTAssertEqual(mouse(.down(0)), .pass, "a token is used once")
    }

    func testLateTapSurvivesDisarm() {
        arm(tap: true); touch(button0); lift(after: 0.1); send(.activationUp)
        XCTAssertEqual(mouse(.down(0), after: 0.1), .consume)
    }

    func testLateTapsKeepOrder() {
        arm(tap: true); touch(center); lift(after: 0.05); touch(button0); lift(after: 0.05)
        XCTAssertEqual(mouse(.down(0)), .pass)
        XCTAssertEqual(mouse(.up(0)), .pass)
        XCTAssertEqual(mouse(.down(0)), .consume)
    }

    func testTokenLimits() {
        arm(tap: true); touch(button0); lift(after: 0.1)
        XCTAssertEqual(mouse(.down(0), after: 0.4), .pass, "expired")
        setUp(); arm(tap: false); touch(button0); lift(after: 0.1)
        XCTAssertEqual(mouse(.down(0)), .pass, "tap-to-click off")
        setUp(); arm(tap: true); touch(button0); lift(after: 0.5)
        XCTAssertEqual(mouse(.down(0)), .pass, "held too long to be a tap")
        setUp(); arm(tap: true); touch(button0); _ = mouse(.down(0)); _ = mouse(.up(0)); lift()
        XCTAssertEqual(mouse(.down(0)), .pass, "already clicked physically")
        setUp(); arm(tap: true); touch(button0); lift(after: 0.1)
        XCTAssertEqual(mouse(.down(1)), .pass, "a tap never produces a right click")
    }

    // MARK: blocking and tap loss

    func testBlockResetsAndPreventsArming() {
        arm()
        let fx = send(.block(.locked))
        XCTAssertTrue(fx.contains(.syncPointer) && fx.contains(.hideHUD))
        XCTAssertEqual(send(.activationDown(tapToClick: false)), [])
        XCTAssertFalse(e.wantsFreeze)
        XCTAssertEqual(send(.unblock(.locked)), [])
        XCTAssertEqual(e.phase, .inactive)
        arm()
        XCTAssertEqual(e.phase, .ready)
    }

    func testEachBlockReasonIsClearedSeparately() {
        send(.block(.locked)); send(.block(.asleep)); send(.block(.asleep))
        send(.unblock(.asleep)); arm()
        XCTAssertEqual(e.phase, .inactive, "waking must not unblock a locked screen")
        send(.unblock(.locked)); arm()
        XCTAssertEqual(e.phase, .ready)
    }

    func testTapLossForgetsClicks() {
        arm(); touch(button0)
        XCTAssertEqual(mouse(.down(0)), .consume)
        XCTAssertTrue(send(.tapLost).contains(.syncPointer))
        XCTAssertEqual(e.phase, .inactive)
        XCTAssertEqual(mouse(.up(0)), .pass)
        lift()
        // token
        arm(tap: true); touch(button0); lift(after: 0.1); send(.tapLost)
        XCTAssertEqual(mouse(.down(0)), .pass)
        // tap still in progress
        arm(tap: true); touch(button0); send(.tapLost); lift()
        XCTAssertEqual(mouse(.down(0)), .pass)
    }

    // MARK: taps interrupted by the keyboard

    func testTapInterruptedByKeyIsStillConsumed() {
        for zone in [button0, left] {
            for key in [Input.activationUp, .otherKeyDown] {
                setUp(); arm(tap: true); touch(zone); send(key)
                XCTAssertEqual(runs(lift(after: 0.1)), [])
                XCTAssertEqual(mouse(.down(0), after: 0.1), .consume)
                XCTAssertEqual(mouse(.up(0)), .consume)
                XCTAssertEqual(mouse(.down(0)), .pass)
            }
        }
    }

    func testInterruptedTapSurvivesRearming() {
        arm(tap: true); touch(button0); send(.activationUp); arm(tap: true); lift()
        XCTAssertEqual(mouse(.down(0)), .consume)
    }

    func testTapInterruptedByKeyThenRelease() {
        arm(tap: true); touch(button0); send(.otherKeyDown); send(.activationUp); lift()
        XCTAssertEqual(mouse(.down(0)), .consume)
    }

    func testInterruptedTouchThatIsNoTapMakesNoToken() {
        func start(tap: Bool = true) { setUp(); arm(tap: tap); touch(button0); send(.activationUp) }
        start(); touch(button0, center); touch(button0); lift()
        XCTAssertEqual(mouse(.down(0)), .pass, "second finger")
        start(); touch(Point(0.2, 0.9)); lift()
        XCTAssertEqual(mouse(.down(0)), .pass, "moved")
        start(); lift(after: 0.5)
        XCTAssertEqual(mouse(.down(0)), .pass, "too long")
        start(); _ = mouse(.down(0)); _ = mouse(.up(0)); lift()
        XCTAssertEqual(mouse(.down(0)), .pass, "clicked physically")
        start(tap: false); lift()
        XCTAssertEqual(mouse(.down(0)), .pass, "tap-to-click off")
        setUp(); arm(tap: true); touch(center); send(.activationUp); lift()
        XCTAssertEqual(mouse(.down(0)), .pass, "center")
    }

    // MARK: config swap

    func testConfigSwapWaitsForInactive() {
        var c = Config.default
        c.buttons.removeLast()
        arm(); e.update(config: c)
        XCTAssertEqual(e.config.buttons.count, 3)
        send(.activationUp)
        XCTAssertEqual(e.config.buttons.count, 2)
    }
}
