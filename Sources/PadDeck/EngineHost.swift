import ApplicationServices
import PadDeckCore

extension Config.ActivationKey {
    var keyCode: CGKeyCode {
        switch self {
        case .rightCommand: 54
        case .rightOption: 61
        case .rightControl: 62
        case .rightShift: 60
        case .fn: 63
        case .leftControl: 59
        case .leftOption: 58
        }
    }
    /// Device-dependent flag that tells the right key from the left one. fn has only its generic flag.
    var deviceBit: UInt64 {
        switch self {
        case .rightCommand: 0x10
        case .rightOption: 0x40
        case .rightControl: 0x2000
        case .rightShift: 0x04
        case .fn: CGEventFlags.maskSecondaryFn.rawValue
        case .leftControl: 0x01
        case .leftOption: 0x20
        }
    }
    var genericFlag: CGEventFlags {
        switch self {
        case .rightCommand: .maskCommand
        case .rightOption, .leftOption: .maskAlternate
        case .rightControl, .leftControl: .maskControl
        case .rightShift: .maskShift
        case .fn: .maskSecondaryFn
        }
    }
    /// Physically up. Both sources must agree, so an unreliable one cannot cut off a held key.
    var isUp: Bool {
        !CGEventSource.keyState(.hidSystemState, key: keyCode)
            && !CGEventSource.flagsState(.hidSystemState).contains(genericFlag)
    }
}

/// Owns the engine behind one lock. Touch frames, the event tap and timers all go through here.
/// The callbacks are set once at launch, before any other thread runs.
final class EngineHost: @unchecked Sendable {
    let pointer = PointerLock()
    /// Called with the lock held so effects keep their order. Must only enqueue work.
    var onEffects: ([Effect], Config) -> Void = { _, _ in }
    /// Called on the watchdog queue.
    var onPermissionLost: () -> Void = {}

    private let lock = NSLock()
    private var engine: PadEngine
    private var tapToClick = false
    private var watchdog: DispatchSourceTimer?
    private let watchdogQueue = DispatchQueue(label: "paddeck.watchdog", qos: .userInteractive)

    init(config: Config) {
        engine = PadEngine(config: config)
        pointer.wantsFreeze = { [unowned self] in lock.withLock { engine.wantsFreeze } }
    }

    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func update(config: Config) { lock.withLock { engine.update(config: config) } }
    func update(tapToClick: Bool) { lock.withLock { self.tapToClick = tapToClick } }

    func send(_ input: Input) {
        let sync = lock.withLock {
            let effects = engine.handle(input, at: now)
            if !effects.isEmpty { onEffects(effects, engine.config) }
            updateWatchdog()
            return effects.contains(.syncPointer)
        }
        if sync { pointer.sync() }
    }

    /// Cancels everything and frees the pointer.
    func reset() {
        send(.reset)
        pointer.sync()
    }

    func mouse(_ event: MouseEvent) -> Verdict {
        lock.withLock { engine.mouse(event, at: now) }
    }

    func flagsChanged(keyCode: Int64, flags: CGEventFlags) {
        let (keys, tap) = lock.withLock { (engine.config.activationKeys, tapToClick) }
        guard let key = keys.first(where: { Int64($0.keyCode) == keyCode }) else { return }
        if flags.rawValue & key.deviceBit != 0 {
            send(.activationDown(tapToClick: tap))
        } else if !keys.contains(where: { flags.rawValue & $0.deviceBit != 0 }) {
            send(.activationUp)
        }
    }

    /// While armed, checks the real key state in case the key-up event was missed. Lock held.
    private func updateWatchdog() {
        guard engine.isArmed != (watchdog != nil) else { return }
        guard engine.isArmed else {
            watchdog?.cancel()
            watchdog = nil
            return
        }
        let keys = engine.config.activationKeys
        let timer = DispatchSource.makeTimerSource(queue: watchdogQueue)
        var ticks = 0, missing = 0
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            ticks += 1
            missing = keys.allSatisfy(\.isUp) ? missing + 1 : 0
            if missing == 2 { send(.activationUp) }
            if ticks % 10 == 0, !AXIsProcessTrusted() { onPermissionLost() }
        }
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
        timer.resume()
        watchdog = timer
    }
}
