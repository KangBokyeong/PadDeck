import ApplicationServices
import PadDeckCore

/// Marks events this app creates, so the tap leaves them alone.
let ownEventTag: Int64 = 0x5041_4444

/// Holds the pointer still while the pad is in use.
final class PointerLock: @unchecked Sendable {
    /// true: also detach the pointer from the mouse, in addition to dropping moves and warping back.
    /// Set to false if detaching has no effect, or if `kill -9` leaves the pointer stuck.
    static let useAssociation = true

    var wantsFreeze: () -> Bool = { false }
    /// Called on any thread.
    var onError: (String?) -> Void = { _ in }

    private let lock = NSLock()
    private var frozen = false
    /// Stays set until the system confirms the release, so a failed one is retried by the next `sync`.
    private var needsRelease = false
    private var anchor: CGPoint?
    private var closed = false

    /// Applies the engine's current wish. Reading it here, inside the lock, keeps
    /// calls from different threads from being applied out of order.
    func sync() {
        lock.withLock {
            let want = !closed && wantsFreeze()
            guard want else {
                frozen = false
                return release()
            }
            if !frozen {
                frozen = true
                needsRelease = true
                anchor = CGEvent(source: nil)?.location
                if Self.useAssociation {
                    let r = CGAssociateMouseAndMouseCursorPosition(0)
                    onError(r == .success ? nil : "포인터를 고정할 수 없습니다 (\(r.rawValue))")
                }
            }
        }
    }

    /// Called for each dropped move: puts the pointer back if the system moved it anyway.
    func hold() {
        lock.withLock {
            guard frozen, let anchor, let p = CGEvent(source: nil)?.location,
                  hypot(p.x - anchor.x, p.y - anchor.y) > 0.5 else { return }
            CGWarpMouseCursorPosition(anchor)
        }
    }

    /// Frees the pointer even if this app never froze it (for example after an earlier crash).
    func forceRelease() { lock.withLock { frozen = false; needsRelease = true; release() } }

    /// Final release. Later calls to `sync` cannot freeze again.
    func shutdown() { lock.withLock { closed = true; frozen = false; needsRelease = true; release() } }

    private func release() {
        anchor = nil
        guard needsRelease else { return }
        let r = CGAssociateMouseAndMouseCursorPosition(1)
        needsRelease = r != .success
        onError(needsRelease ? "포인터를 해제할 수 없습니다 (\(r.rawValue))" : nil)
    }
}

/// Sees clicks, pointer moves and keys on its own thread, and drops what the pad handles.
final class EventTap: @unchecked Sendable {
    private let host: EngineHost
    private let lock = NSLock()
    private var port: CFMachPort?

    init(host: EngineHost) { self.host = host }

    var isRunning: Bool {
        lock.withLock { port.map { CFMachPortIsValid($0) && CGEvent.tapIsEnabled(tap: $0) } ?? false }
    }

    /// Call only once Accessibility is granted. Returns whether the system really enabled the tap.
    func start() -> Bool {
        stop()
        let types: [CGEventType] = [
            .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
            .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged, .keyDown, .flagsChanged,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | 1 << CGEventMask($1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, info in
            guard let info else { return Unmanaged.passUnretained(event) }
            let tap = Unmanaged<EventTap>.fromOpaque(info).takeUnretainedValue()
            return tap.handle(type, event) == .pass ? Unmanaged.passUnretained(event) : nil
        }
        func create(_ location: CGEventTapLocation) -> CFMachPort? {
            CGEvent.tapCreate(tap: location, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                              callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque())
        }
        guard let port = create(.cghidEventTap) ?? create(.cgSessionEventTap),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return false }
        lock.withLock { self.port = port }
        // Invalidating the port removes its only source, which ends the run loop and the thread.
        let thread = Thread {
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
            CFRunLoopRun()
        }
        thread.name = "paddeck.tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        CGEvent.tapEnable(tap: port, enable: true)
        return CGEvent.tapIsEnabled(tap: port)
    }

    func stop() {
        lock.withLock {
            guard let port else { return }
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
            self.port = nil
        }
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) -> Verdict {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Events were missed, so start clean.
            host.send(.tapLost)
            lock.withLock { if let port { CGEvent.tapEnable(tap: port, enable: true) } }
            return .pass
        }
        if event.getIntegerValueField(.eventSourceUserData) == ownEventTag { return .pass }
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        switch type {
        case .keyDown:
            host.send(.otherKeyDown)
            return .pass
        case .flagsChanged:
            host.flagsChanged(keyCode: event.getIntegerValueField(.keyboardEventKeycode), flags: event.flags)
            return .pass
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            return host.mouse(.down(button))
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            return host.mouse(.up(button))
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            return move(.dragged(button))
        case .mouseMoved:
            return move(.moved)
        default:
            return .pass
        }
    }

    private func move(_ event: MouseEvent) -> Verdict {
        let verdict = host.mouse(event)
        if verdict == .consume { host.pointer.hold() }
        return verdict
    }
}
