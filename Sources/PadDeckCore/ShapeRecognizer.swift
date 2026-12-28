import Foundation

/// Matches one stroke against templates by comparing evenly spaced points.
/// Works in physical proportions, so a circle on the pad is a circle here.
public struct ShapeRecognizer {
    static let samples = 64
    static let minDiagonal = 0.2        // of the pad height
    static let minThickness = 0.15      // narrower strokes count as lines
    static let closedGap = 0.25         // of the diagonal
    static let minLead = 0.08           // over the second-best shape
    static let rotations = stride(from: -15.0, through: 15, by: 5).map { $0 * .pi / 180 }

    /// In physical proportions, not pad coordinates.
    static let builtIn: [String: [Point]] = [
        "circle": (0...64).map { let t = Double($0) / 64 * 2 * .pi; return Point(cos(t), sin(t)) },
        "check": [Point(0, 0.42), Point(0.35, 0), Point(1.1, 0.9)],
        "z": [Point(0, 1), Point(1, 1), Point(0, 0), Point(1, 0)],
    ]

    private struct Template { let name: String, points: [Point], closed: Bool }
    private let templates: [Template]
    private let threshold: Double

    public init(shapes: [Config.Shape], threshold: Double) {
        self.threshold = threshold
        templates = shapes.compactMap { s in
            guard let physical = s.points.map(Self.physical) ?? Self.builtIn[s.name],
                  let n = Self.normalize(physical) else { return nil }
            return Template(name: s.name, points: n, closed: Self.isClosed(physical))
        }
    }

    /// Whether custom points (pad coordinates) describe something this recognizer could ever accept.
    static func isUsable(_ points: [Point]) -> Bool { normalize(physical(points)) != nil }

    /// `stroke` is in pad coordinates.
    public func match(_ stroke: [Point], duration: Double) -> String? {
        guard stroke.count >= 8, duration <= PadEngine.maxStrokeDuration else { return nil }
        let raw = Self.physical(stroke)
        guard Self.diagonal(raw) >= Self.minDiagonal, let s = Self.normalize(raw) else { return nil }
        let closed = Self.isClosed(raw)
        let ranked = templates.map { (name: $0.name, score: Self.score(s, closed: closed, $0)) }
            .sorted { $0.score > $1.score }
        guard let best = ranked.first, best.score >= threshold else { return nil }
        if ranked.count > 1, best.score - ranked[1].score < Self.minLead { return nil }
        return best.name
    }

    private static func score(_ s: [Point], closed: Bool, _ t: Template) -> Double {
        var d = Double.infinity
        if t.closed {
            guard closed else { return 0 }
            for candidate in [t.points, t.points.reversed()] {
                for shift in 0..<samples { d = min(d, distance(s, candidate, shift: shift)) }
            }
        } else {
            for a in rotations {
                let c = cos(a), n = sin(a)
                d = min(d, distance(s.map { Point($0.x * c - $0.y * n, $0.x * n + $0.y * c) }, t.points, shift: 0))
            }
        }
        return max(0, 1 - d)
    }

    private static func distance(_ a: [Point], _ b: [Point], shift: Int) -> Double {
        var sum = 0.0
        for i in 0..<samples {
            let q = b[(i + shift) % samples]
            sum += hypot(a[i].x - q.x, a[i].y - q.y)
        }
        return sum / Double(samples)
    }

    // MARK: geometry

    private static func physical(_ p: [Point]) -> [Point] { p.map { Point($0.x * PadEngine.aspect, $0.y) } }

    private static func diagonal(_ p: [Point]) -> Double {
        let xs = p.map(\.x), ys = p.map(\.y)
        return hypot((xs.max() ?? 0) - (xs.min() ?? 0), (ys.max() ?? 0) - (ys.min() ?? 0))
    }

    private static func isClosed(_ p: [Point]) -> Bool {
        guard let a = p.first, let b = p.last else { return false }
        return hypot(a.x - b.x, a.y - b.y) < closedGap * diagonal(p)
    }

    /// Resampled, centred, and scaled uniformly to unit RMS radius. nil for dots and near-lines.
    private static func normalize(_ p: [Point]) -> [Point]? {
        guard let r = resample(p) else { return nil }
        let n = Double(samples)
        let cx = r.reduce(0) { $0 + $1.x } / n, cy = r.reduce(0) { $0 + $1.y } / n
        let c = r.map { Point($0.x - cx, $0.y - cy) }
        let xx = c.reduce(0) { $0 + $1.x * $1.x } / n
        let yy = c.reduce(0) { $0 + $1.y * $1.y } / n
        let xy = c.reduce(0) { $0 + $1.x * $1.y } / n
        let rms = (xx + yy).squareRoot()
        guard rms > 1e-6 else { return nil }
        // Extents along and across the main axis.
        let axis = 0.5 * atan2(2 * xy, xx - yy)
        let along = c.map { $0.x * cos(axis) + $0.y * sin(axis) }, across = c.map { $0.y * cos(axis) - $0.x * sin(axis) }
        guard across.max()! - across.min()! >= minThickness * (along.max()! - along.min()!) else { return nil }
        return c.map { Point($0.x / rms, $0.y / rms) }
    }

    private static func resample(_ p: [Point]) -> [Point]? {
        guard p.count >= 2 else { return nil }
        var lengths = [0.0]
        for (a, b) in zip(p, p.dropFirst()) { lengths.append(lengths.last! + hypot(b.x - a.x, b.y - a.y)) }
        let total = lengths.last!
        guard total > 1e-6 else { return nil }
        var out: [Point] = [], j = 1
        for i in 0..<samples {
            let target = total * Double(i) / Double(samples - 1)
            while j < p.count - 1, lengths[j] < target { j += 1 }
            let span = lengths[j] - lengths[j - 1]
            let t = span > 0 ? min(max((target - lengths[j - 1]) / span, 0), 1) : 0
            out.append(Point(p[j - 1].x + (p[j].x - p[j - 1].x) * t, p[j - 1].y + (p[j].y - p[j - 1].y) * t))
        }
        return out
    }
}
