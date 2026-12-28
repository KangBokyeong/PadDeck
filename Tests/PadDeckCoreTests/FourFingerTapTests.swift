import XCTest
@testable import PadDeckCore

final class FourFingerTapTests: XCTestCase {
    private let action = Action.missionControl

    private func engine() -> PadEngine {
        var c = Config.default
        c.fourFingerTap = action
        return PadEngine(config: c)
    }
    private func fingers(_ ids: Range<Int>, dx: Double = 0) -> [Contact] {
        ids.map { Contact(id: $0, p: Point(0.2 + 0.15 * Double($0) + dx, 0.5)) }
    }
    /// Plays (time, contacts) frames and returns how often the action ran.
    private func runs(_ e: inout PadEngine, _ frames: [(Double, [Contact])]) -> Int {
        frames.reduce(0) { n, f in n + e.handle(.frame(f.1), at: f.0).filter { $0 == .run(action) }.count }
    }

    func testStaggeredTapRunsOnceWithoutActivation() {
        var e = engine()
        let tap = [(0.00, fingers(0..<2)), (0.02, fingers(0..<4)), (0.10, fingers(0..<4)), (0.12, fingers(1..<3)), (0.14, [])]
        XCTAssertEqual(runs(&e, tap), 1)
        XCTAssertEqual(e.phase, .inactive)
        XCTAssertEqual(runs(&e, tap.map { ($0.0 + 1, $0.1) }), 1)
    }

    func testOtherFingerCountsDoNothing() {
        for n in [1, 2, 3, 5] {
            var e = engine()
            XCTAssertEqual(runs(&e, [(0, fingers(0..<n)), (0.1, [])]), 0, "\(n) fingers")
        }
    }

    func testSwipeHoldAndRelandingDoNothing() {
        var e = engine()
        XCTAssertEqual(runs(&e, [(0, fingers(0..<4)), (0.1, fingers(0..<4, dx: 0.06)), (0.15, [])]), 0)
        XCTAssertEqual(runs(&e, [(1, fingers(0..<4)), (1.6, [])]), 0)
        XCTAssertEqual(runs(&e, [(2, fingers(0..<3)), (2.05, fingers(0..<1)), (2.1, fingers(0..<1) + fingers(4..<7)), (2.15, [])]), 0)
    }

    func testPhysicalClickAndResetCancel() {
        var e = engine()
        _ = e.handle(.frame(fingers(0..<4)), at: 0)
        _ = e.mouse(.down(0), at: 0.05)
        XCTAssertEqual(runs(&e, [(0.1, [])]), 0)
        _ = e.handle(.frame(fingers(0..<4)), at: 1)
        _ = e.handle(.reset, at: 1.05)
        XCTAssertEqual(runs(&e, [(1.1, [])]), 0)
        // A click or reset with no fingers down leaves the next tap alone.
        _ = e.mouse(.down(0), at: 2)
        _ = e.handle(.reset, at: 2)
        XCTAssertEqual(runs(&e, [(2.1, fingers(0..<4)), (2.2, [])]), 1)
    }

    func testOffWhenLockedOrUnset() {
        var e = engine()
        _ = e.handle(.block(.locked), at: 0)
        XCTAssertEqual(runs(&e, [(0.1, fingers(0..<4)), (0.2, [])]), 0)
        var off = PadEngine(config: .default)
        XCTAssertEqual(runs(&off, [(0, fingers(0..<4)), (0.1, [])]), 0)
    }

    func testConfig() throws {
        let c = try Config.load(Data(#"{"fourFingerTap":{"type":"shortcut","keys":"ctrl+shift+cmd+4"}}"#.utf8))
        XCTAssertEqual(c.fourFingerTap, .shortcut(KeyCombo("ctrl+shift+cmd+4")!))
        XCTAssertNil(Config.default.fourFingerTap)
        XCTAssertThrowsError(try Config.load(Data(#"{"fourFingerTap":{"type":"banana"}}"#.utf8)))
    }
}
