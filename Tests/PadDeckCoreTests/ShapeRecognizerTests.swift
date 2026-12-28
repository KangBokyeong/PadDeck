import XCTest
@testable import PadDeckCore

final class ShapeRecognizerTests: XCTestCase {
    private let aspect = PadEngine.aspect
    private let r = ShapeRecognizer(shapes: Config.default.shapes, threshold: Config.default.shapeThreshold)

    private struct RNG: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 {
            s &+= 0x9E3779B97F4A7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    /// Points in pad-height units, converted to normalized pad coordinates.
    private func pad(_ pts: [Point]) -> [Point] { pts.map { Point($0.x / aspect, $0.y) } }

    private func arc(from a: Double, sweep: Double, r: Double = 0.25, n: Int = 60) -> [Point] {
        pad((0...n).map { let t = a + sweep * Double($0) / Double(n); return Point(0.8 + r * cos(t), 0.4 + r * sin(t)) })
    }
    private func path(_ v: [Point], per: Int = 20) -> [Point] {
        var out = [v[0]]
        for (a, b) in zip(v, v.dropFirst()) {
            for i in 1...per { let t = Double(i) / Double(per); out.append(Point(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)) }
        }
        return out
    }
    private func noisy(_ pts: [Point], seed: UInt64, _ amount: Double = 0.012) -> [Point] {
        var g = RNG(s: seed)
        return pts.map { Point($0.x + .random(in: -amount...amount, using: &g), $0.y + .random(in: -amount...amount, using: &g)) }
    }
    private func match(_ p: [Point], _ d: Double = 0.8) -> String? { r.match(p, duration: d) }

    private var check: [Point] { path(pad([Point(0.5, 0.4), Point(0.68, 0.2), Point(1.05, 0.65)])) }
    private var z: [Point] { path(pad([Point(0.5, 0.65), Point(0.95, 0.65), Point(0.5, 0.2), Point(0.95, 0.2)])) }

    func testCircleAnyStartAndDirection() {
        for i in 0..<8 {
            for dir in [1.0, -1.0] {
                let c = arc(from: Double(i) * .pi / 4, sweep: dir * 2 * .pi)
                XCTAssertEqual(match(c), "circle")
                XCTAssertEqual(match(noisy(c, seed: UInt64(i))), "circle")
            }
        }
    }

    func testImperfectCircles() {
        XCTAssertEqual(match(arc(from: 1, sweep: 1.9 * .pi)), "circle")
        XCTAssertEqual(match(arc(from: 1, sweep: 2.1 * .pi)), "circle")
        // 25% wider than tall
        let oval = arc(from: 1.5, sweep: 2 * .pi).map { Point(0.5 + ($0.x - 0.5) * 1.25, $0.y) }
        XCTAssertEqual(match(oval), "circle")
    }

    func testCheckAndZ() {
        XCTAssertEqual(match(check), "check")
        XCTAssertEqual(match(z), "z")
        for s in 1...20 {
            XCTAssertEqual(match(noisy(check, seed: UInt64(s))), "check")
            XCTAssertEqual(match(noisy(z, seed: UInt64(s))), "z")
        }
    }

    func testCheckAndZProportions() {
        XCTAssertEqual(match(path(pad([Point(0.5, 0.35), Point(0.6, 0.2), Point(1.0, 0.7)]))), "check")
        XCTAssertEqual(match(path(pad([Point(0.5, 0.45), Point(0.72, 0.2), Point(1.1, 0.6)]))), "check")
        XCTAssertEqual(match(path(pad([Point(0.5, 0.6), Point(1.05, 0.62), Point(0.5, 0.25), Point(1.05, 0.22)]))), "z")
        XCTAssertEqual(match(path(pad([Point(0.5, 0.7), Point(0.85, 0.7), Point(0.5, 0.2), Point(0.85, 0.2)]))), "z")
    }

    func testRejectsOtherStrokes() {
        XCTAssertNil(match(path([Point(0.2, 0.3), Point(0.8, 0.3)])), "horizontal line")
        XCTAssertNil(match(path([Point(0.3, 0.1), Point(0.6, 0.7)])), "diagonal line")
        XCTAssertNil(match(noisy(path([Point(0.3, 0.1), Point(0.6, 0.7)]), seed: 3)), "wobbly line")
        XCTAssertNil(match(Array(repeating: Point(0.5, 0.5), count: 40)), "dot")
        XCTAssertNil(match(arc(from: 0, sweep: 2 * .pi, r: 0.05)), "tiny circle")
        XCTAssertNil(match([Point(0.2, 0.2), Point(0.5, 0.6)]), "too few points")
        XCTAssertNil(match([]), "empty")
        XCTAssertNil(match(arc(from: 0, sweep: .pi)), "half circle")
        XCTAssertNil(match(arc(from: 0, sweep: 1.4 * .pi)), "open arc")
        XCTAssertNil(match(arc(from: 0, sweep: 4 * .pi, n: 120)), "double circle")
        XCTAssertNil(match(Array(check.reversed())), "backwards check")
        XCTAssertNil(match(arc(from: 0, sweep: 2 * .pi), 3.5), "too slow")
    }

    func testRejectsScribbles() {
        var accepted = 0
        for s in 1...300 {
            var g = RNG(s: UInt64(s) &* 7919)
            let v = (0..<9).map { _ in Point(.random(in: 0.15...0.85, using: &g), .random(in: 0.05...0.78, using: &g)) }
            if match(path(v, per: 10)) != nil { accepted += 1 }
        }
        XCTAssertLessThanOrEqual(accepted, 3)
    }

    func testRejectsAmbiguousTemplates() {
        let a = [Point(0.2, 0.8), Point(0.2, 0.2), Point(0.6, 0.2)]
        let b = [Point(0.2, 0.8), Point(0.2, 0.2), Point(0.62, 0.2)]
        let one = ShapeRecognizer(shapes: [.init(name: "a", points: a, action: .missionControl)], threshold: 0.75)
        XCTAssertEqual(one.match(path(a), duration: 0.5), "a")
        let two = ShapeRecognizer(shapes: [.init(name: "a", points: a, action: .missionControl),
                                           .init(name: "b", points: b, action: .missionControl)], threshold: 0.75)
        XCTAssertNil(two.match(path(a), duration: 0.5))
    }

    func testClosedCustomShape() {
        let tri = [Point(0.3, 0.2), Point(0.7, 0.2), Point(0.5, 0.75), Point(0.3, 0.2)]
        let shapes = Config.default.shapes + [.init(name: "tri", points: tri, action: .missionControl)]
        let r = ShapeRecognizer(shapes: shapes, threshold: 0.75)
        XCTAssertEqual(r.match(path(tri), duration: 1), "tri")
        XCTAssertEqual(r.match(path([tri[1], tri[2], tri[0], tri[1]]), duration: 1), "tri")
        XCTAssertEqual(r.match(arc(from: 0, sweep: 2 * .pi), duration: 1), "circle")
    }

    /// A custom L next to the built-in shapes, drawn with varied proportions, tilt and noise.
    func testCustomLDoesNotCollideWithBuiltIns() {
        let l = Config.Shape(name: "L", points: [Point(0.4, 0.75), Point(0.4, 0.25), Point(0.6, 0.25)], action: .missionControl)
        let r = ShapeRecognizer(shapes: Config.default.shapes + [l], threshold: Config.default.shapeThreshold)
        func tally(_ name: String, _ variants: [[Point]]) -> [String: Int] {
            var out: [String: Int] = [:], seed: UInt64 = 1
            for v in variants {
                for deg in [-12.0, -6, 0, 6, 12] {
                    let a = deg * .pi / 180
                    let turned = v.map { Point(0.8 + ($0.x * cos(a) - $0.y * sin(a)) * 0.5, 0.45 + ($0.x * sin(a) + $0.y * cos(a)) * 0.5) }
                    out[r.match(noisy(path(pad(turned)), seed: seed), duration: 0.8) ?? "none", default: 0] += 1
                    seed += 1
                }
            }
            print("TALLY", name, out)
            return out
        }
        let ls = [0.4, 0.55, 0.7, 0.85, 1.0].map { [Point(0, 0.5), Point(0, -0.5), Point($0, -0.5)] }
        let checks = [(0.25, 0.3), (0.35, 0.42), (0.3, 0.5), (0.45, 0.4), (0.2, 0.5)].map { x, y in
            [Point(-x, y - 0.4), Point(0, -0.4), Point(0.7, 0.5)]
        }
        let zs = [0.7, 1.0, 1.3].map { [Point(-$0 / 2, 0.5), Point($0 / 2, 0.5), Point(-$0 / 2, -0.5), Point($0 / 2, -0.5)] }
        let gotL = tally("L", ls), gotCheck = tally("check", checks), gotZ = tally("z", zs)
        XCTAssertTrue(Set(gotL.keys).isSubset(of: ["L", "none"]))
        XCTAssertGreaterThanOrEqual(gotL["L", default: 0], 20) // of 25
        XCTAssertNil(gotCheck["L"])
        XCTAssertNil(gotZ["L"])
        for i in 0..<8 {
            XCTAssertEqual(r.match(arc(from: Double(i) * .pi / 4, sweep: 2 * .pi), duration: 0.8), "circle")
        }
    }
}
