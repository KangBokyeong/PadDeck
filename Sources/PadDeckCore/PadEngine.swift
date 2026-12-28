public struct Contact: Equatable, Sendable {
    public var id: Int
    public var p: Point
    public init(id: Int, p: Point) { self.id = id; self.p = p }
}

public enum Side: Equatable, Sendable { case left, right }
public enum Zone: Equatable, Sendable { case left, right, button(Int), center }

public enum Input {
    case activationDown(tapToClick: Bool), activationUp, otherKeyDown
    /// Every finger currently touching the pad.
    case frame([Contact])
    case reset
    /// The event tap missed events: also forget clicks in progress.
    case tapLost
    /// Cancels everything and refuses activation until every reason is cleared.
    case block(BlockReason), unblock(BlockReason)
}

public enum BlockReason: Sendable { case locked, sessionInactive, asleep }

public enum Effect: Equatable {
    /// `wantsFreeze` may have changed.
    case syncPointer
    case showHUD, hideHUD
    case highlight(Zone?)
    case sliderBegin(Side), sliderStep(Side, Int)
    case run(Action)
    case shape([Point], duration: Double)
}

public enum MouseEvent: Equatable { case moved, down(Int), dragged(Int), up(Int) }
public enum Verdict: Equatable { case pass, consume }

public struct SliderAccumulator {
    /// A full-height swipe at sensitivity 1 covers the whole range.
    public static let stepsPerPad = 32
    private var pending = 0.0
    private let scale: Double
    init(sensitivity: Double) { scale = Double(Self.stepsPerPad) * sensitivity }

    /// Returns whole steps and keeps the remainder.
    mutating func add(dy: Double) -> Int {
        pending += dy * scale
        let whole = pending.rounded(.towardZero)
        pending -= whole
        return Int(whole)
    }
}

/// Recognizes a quick tap with exactly four fingers. Swipes, pinches, presses and resting hands do not count.
struct FourFingerTap {
    static let maxDuration = 0.35, slop = 4.0   // seconds, millimetres
    private var began: Double?
    private var starts: [Int: Point] = [:]
    private var count = 0, peak = 0
    private var spoiled = false

    /// Ignores the fingers now on the pad until all of them lift.
    mutating func spoil() { if count > 0 { spoiled = true } }

    /// Returns true when the last finger of a valid tap lifts.
    mutating func update(_ contacts: [Contact], _ now: Double) -> Bool {
        guard !contacts.isEmpty else {
            let tapped = !spoiled && peak == 4 && began.map { now - $0 < Self.maxDuration } == true
            self = FourFingerTap()
            return tapped
        }
        began = began ?? now
        for c in contacts {
            guard let s = starts[c.id] else {
                if count < peak { spoiled = true }  // a finger landed after another had lifted
                starts[c.id] = c.p
                continue
            }
            let dx = (c.p.x - s.x) * PadEngine.width, dy = (c.p.y - s.y) * PadEngine.height
            if dx * dx + dy * dy > Self.slop * Self.slop { spoiled = true }
        }
        count = contacts.count
        peak = max(peak, count)
        return false
    }
}

/// Decides what touches and mouse events mean. Pure: the caller supplies the clock and performs the effects.
public struct PadEngine {
    public enum Phase: Equatable { case inactive, ready, slider(Side), button(Int), stroke, spent, passthrough, suspended }

    /// Trackpad size in millimetres.
    static let width = 124.8, height = 76.8
    public static let aspect = width / height
    static let slop = 2.0
    static let tapMaxDuration = 0.3, tokenLifetime = 0.35
    static let maxStrokeDuration = 3.0

    private struct Touch {
        let id: Int
        let start: Point
        let began: Double
        let zone: Zone
        var last: Point
        var moved = false
        var clicked = false
        var inside = true
        var points: [Point]
        var accumulator: SliderAccumulator

        mutating func track(_ p: Point) {
            last = p
            let dx = (p.x - start.x) * PadEngine.width, dy = (p.y - start.y) * PadEngine.height
            if dx * dx + dy * dy > PadEngine.slop * PadEngine.slop { moved = true }
        }
    }
    /// What to do with the click macOS synthesizes after a tap has already ended.
    private struct TapToken { let consume: Bool, expires: Double }

    public private(set) var config: Config
    public private(set) var phase = Phase.inactive
    private var pendingConfig: Config?
    private var fingers = 0
    private var touch: Touch?
    /// A possible tap whose gesture was cancelled by the keyboard while the finger was still down.
    private var interrupted: Touch?
    private var blocks: Set<BlockReason> = []
    private var fourFingerTap = FourFingerTap()
    private var tapToClick = false
    private var tokens: [TapToken] = []
    private var disposition: [Int: Verdict] = [:]

    public init(config: Config) { self.config = config }

    public var isArmed: Bool { phase != .inactive }
    public var wantsFreeze: Bool {
        switch phase {
        case .ready, .slider, .button, .stroke, .spent: true
        case .inactive, .passthrough, .suspended: false
        }
    }

    /// Takes effect immediately, or as soon as the pad is released.
    public mutating func update(config new: Config) {
        if phase == .inactive { config = new } else { pendingConfig = new }
    }

    public static func zone(at p: Point, config: Config) -> Zone {
        if p.y >= 1 - config.zones.topHeight, !config.buttons.isEmpty {
            let n = config.buttons.count
            return .button(min(max(Int(p.x * Double(n)), 0), n - 1))
        }
        if p.x < config.zones.sideWidth, config.left.kind != .none { return .left }
        if p.x > 1 - config.zones.sideWidth, config.right.kind != .none { return .right }
        return .center
    }

    // MARK: touches and keys

    public mutating func handle(_ input: Input, at now: Double) -> [Effect] {
        switch input {
        case .activationDown(let tap):
            guard phase == .inactive, blocks.isEmpty else { return [] }
            tapToClick = tap
            phase = fingers == 0 ? .ready : .passthrough
            return [.syncPointer, .showHUD]
        case .activationUp, .reset:
            if case .reset = input { fourFingerTap.spoil() }
            guard phase != .inactive else { return [] }
            interrupted = touch ?? interrupted
            leave(to: .inactive)
            if let c = pendingConfig { config = c; pendingConfig = nil }
            return [.syncPointer, .hideHUD]
        case .otherKeyDown:
            guard phase != .inactive, phase != .suspended else { return [] }
            interrupted = touch ?? interrupted
            leave(to: .suspended)
            return [.syncPointer, .hideHUD]
        case .tapLost:
            let effects = handle(.reset, at: now)
            disposition = [:]
            tokens = []
            interrupted = nil
            return effects
        case .block(let reason):
            blocks.insert(reason)
            return handle(.reset, at: now)
        case .unblock(let reason):
            blocks.remove(reason)
            return []
        case .frame(let contacts):
            // Works without the activation key.
            let tapped = fourFingerTap.update(contacts, now)
            let effects = frame(contacts, now)
            guard tapped, blocks.isEmpty, let action = config.fourFingerTap else { return effects }
            return effects + [.run(action)]
        }
    }

    private mutating func leave(to next: Phase) {
        touch = nil
        phase = next
    }

    private mutating func frame(_ contacts: [Contact], _ now: Double) -> [Effect] {
        fingers = contacts.count
        followInterrupted(contacts, now)
        switch phase {
        case .inactive, .suspended:
            return []
        case .passthrough:
            guard contacts.isEmpty else { return [] }
            phase = .ready
            return [.syncPointer]
        case .ready, .slider, .button, .stroke, .spent:
            break
        }
        if contacts.count > 1 {
            leave(to: .passthrough)
            return [.highlight(nil), .syncPointer]
        }
        guard let c = contacts.first else { return lift(now) }
        if touch?.id == c.id { return move(to: c.p, now) }
        // New finger, or the only finger changed identity: never run the old touch.
        let cancelled: [Effect] = touch == nil ? [] : [.highlight(nil)]
        return cancelled + begin(c, now)
    }

    /// macOS still turns an interrupted tap into a click, so its token is still needed.
    private mutating func followInterrupted(_ contacts: [Contact], _ now: Double) {
        guard let t = interrupted else { return }
        if contacts.isEmpty {
            addToken(for: t, now)
            interrupted = nil
        } else if contacts.count == 1, contacts[0].id == t.id {
            interrupted?.track(contacts[0].p)
        } else {
            interrupted = nil
        }
    }

    private mutating func addToken(for t: Touch, _ now: Double) {
        guard tapToClick, !t.moved, !t.clicked, now - t.began < Self.tapMaxDuration else { return }
        tokens.append(TapToken(consume: t.zone != .center, expires: now + Self.tokenLifetime))
    }

    private mutating func begin(_ c: Contact, _ now: Double) -> [Effect] {
        let zone = Self.zone(at: c.p, config: config)
        let slider = zone == .left ? config.left : config.right
        touch = Touch(id: c.id, start: c.p, began: now, zone: zone, last: c.p, points: [c.p],
                      accumulator: SliderAccumulator(sensitivity: slider.sensitivity))
        switch zone {
        case .left: phase = .slider(.left)
        case .right: phase = .slider(.right)
        case .center: phase = .stroke
        case .button(let i):
            phase = .button(i)
            return [.highlight(zone)]
        }
        return []
    }

    private mutating func move(to p: Point, _ now: Double) -> [Effect] {
        guard var t = touch else { return [] }
        defer { touch = t }
        let dy = p.y - t.last.y
        let wasMoved = t.moved
        t.track(p)

        switch phase {
        case .slider(let side):
            guard t.moved else { return [] }
            // Travel up to the slop is dropped so the value never jumps at touchdown.
            guard wasMoved else { return [.sliderBegin(side)] }
            let n = t.accumulator.add(dy: dy)
            return n == 0 ? [] : [.sliderStep(side, n)]
        case .button:
            let inside = Self.zone(at: p, config: config) == t.zone
            guard inside != t.inside else { return [] }
            t.inside = inside
            return [.highlight(inside ? t.zone : nil)]
        case .stroke:
            // A longer stroke is rejected anyway; stop storing points.
            if now - t.began <= Self.maxStrokeDuration { t.points.append(p) }
            return []
        default:
            return []
        }
    }

    private mutating func lift(_ now: Double) -> [Effect] {
        guard let t = touch else { return [] }
        let ended = phase
        leave(to: .ready)
        addToken(for: t, now)
        switch ended {
        case .button(let i):
            return t.inside ? [.highlight(nil), .run(config.buttons[i].action)] : []
        case .stroke:
            return t.moved ? [.shape(t.points, duration: now - t.began)] : []
        default:
            return []
        }
    }

    // MARK: mouse events

    public mutating func mouse(_ event: MouseEvent, at now: Double) -> Verdict {
        switch event {
        case .moved:
            return wantsFreeze ? .consume : .pass
        case .down(let button):
            fourFingerTap.spoil()
            let verdict = decideDown(button, now)
            disposition[button] = verdict
            return verdict
        case .dragged(let button):
            return wantsFreeze ? .consume : disposition[button] ?? .pass
        case .up(let button):
            return disposition.removeValue(forKey: button) ?? .pass
        }
    }

    private mutating func decideDown(_ button: Int, _ now: Double) -> Verdict {
        tokens.removeAll { $0.expires < now }
        // One-finger taps only ever produce left clicks.
        if button == 0, !tokens.isEmpty { return tokens.removeFirst().consume ? .consume : .pass }
        interrupted?.clicked = true
        switch phase {
        case .slider, .button:
            touch?.clicked = true
            return .consume
        case .stroke:
            touch?.clicked = true
            if touch?.moved == true { return .consume }
            phase = .spent
            return .pass
        default:
            return .pass
        }
    }
}
