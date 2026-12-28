import AppKit
import AudioToolbox
import CoreAudio
import PadDeckCore

/// Performs actions. Everything except the `report` callback runs on `queue`.
final class Actions: @unchecked Sendable {
    let queue = DispatchQueue(label: "paddeck.actions", qos: .userInteractive)
    /// What a result belongs to, so a success clears only its own earlier failure.
    enum Source: Hashable { case volume, brightness, scroll, action(Action), openConfig }
    /// Message on failure, nil on success. Called on any thread.
    var report: (Source, String?) -> Void = { _, _ in }
    /// The slider's new value, 0...1.
    var onValue: (Side, Double) -> Void = { _, _ in }

    private let source: CGEventSource? = {
        let s = CGEventSource(stateID: .privateState)
        s?.userData = ownEventTag
        s?.localEventsSuppressionInterval = 0
        return s
    }()

    // MARK: sliders

    private struct Active { let side: Side, source: Source, set: (Float) -> String?, unmute: () -> String?; var value: Float }
    private var active: Active?

    /// Reads the current value once; steps then move it, so touching never changes it.
    func sliderBegin(_ side: Side, _ slider: Config.Slider) {
        active = nil
        switch slider.kind {
        case .none, .scroll:
            return
        case .volume:
            guard let v = Volume(), let value = v.get() else { return report(.volume, "현재 출력 장치는 음량을 조절할 수 없습니다") }
            active = Active(side: side, source: .volume, set: v.set, unmute: v.unmute, value: value)
        case .brightness:
            guard let b = Brightness(), let value = b.get() else { return report(.brightness, "내장 디스플레이 밝기를 조절할 수 없습니다") }
            active = Active(side: side, source: .brightness, set: b.set, unmute: { nil }, value: value)
        }
        if let active { onValue(side, Double(active.value)) }
    }

    /// Returns whether anything changed.
    func sliderStep(_ side: Side, _ slider: Config.Slider, _ steps: Int) -> Bool {
        if slider.kind == .scroll {
            scroll(steps)
            return true
        }
        guard var a = active, a.side == side else { return false }
        if steps > 0, let error = a.unmute() { report(a.source, error); return false }
        let old = a.value
        a.value = min(max(old + Float(steps) / Float(SliderAccumulator.stepsPerPad), 0), 1)
        guard a.value != old else { return false }
        let error = a.set(a.value)
        report(a.source, error)
        guard error == nil else { return false }
        active = a
        onValue(side, Double(a.value))
        return true
    }

    private func scroll(_ steps: Int) {
        guard let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1,
                              wheel1: Int32(steps * 40), wheel2: 0, wheel3: 0) else { return report(.scroll, "스크롤 이벤트를 만들 수 없습니다") }
        post(e, flags: [])
        report(.scroll, nil)
    }

    // MARK: actions

    func run(_ action: Action) {
        let done: @Sendable (String?) -> Void = { [report] in report(.action(action), $0) }
        switch action {
        case .media(let command): done(media(command))
        case .shortcut(let combo): done(shortcut(combo))
        case .open(let target): open(target, done)
        case .shell(let command): runShell(command, done: done)
        case .missionControl: open("/System/Applications/Mission Control.app", done)
        }
    }

    /// Flags are always explicit, so the held activation key never leaks in.
    private func post(_ e: CGEvent, flags: CGEventFlags) {
        e.flags = flags
        e.setIntegerValueField(.eventSourceUserData, value: ownEventTag)
        e.post(tap: .cgSessionEventTap)
    }

    private func shortcut(_ combo: KeyCombo) -> String? {
        // Generic flag plus the left-hand device bit.
        var raw: UInt64 = 0
        for m in combo.modifiers {
            switch m {
            case .cmd: raw |= CGEventFlags.maskCommand.rawValue | 0x08
            case .shift: raw |= CGEventFlags.maskShift.rawValue | 0x02
            case .opt: raw |= CGEventFlags.maskAlternate.rawValue | 0x20
            case .ctrl: raw |= CGEventFlags.maskControl.rawValue | 0x01
            }
        }
        // Real arrow and function keys carry these; system shortcuts look for them.
        let arrows: ClosedRange<UInt16> = 123...126
        let function: Set<UInt16> = [96, 97, 98, 99, 100, 101, 103, 109, 111, 115, 116, 117, 118, 119, 120, 121, 122]
        if arrows.contains(combo.keyCode) { raw |= CGEventFlags.maskSecondaryFn.rawValue | CGEventFlags.maskNumericPad.rawValue }
        if function.contains(combo.keyCode) { raw |= CGEventFlags.maskSecondaryFn.rawValue }
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: false)
        else { return "단축키 이벤트를 만들 수 없습니다" }
        post(down, flags: CGEventFlags(rawValue: raw))
        post(up, flags: CGEventFlags(rawValue: raw))
        return nil
    }

    private func media(_ command: MediaCommand) -> String? {
        // NX_KEYTYPE_* values from IOKit/hidsystem/ev_keymap.h
        let key: Int = switch command {
        case .playPause: 16
        case .next: 17
        case .previous: 18
        case .mute: 7
        }
        for state in [0xA, 0xB] {       // down, up
            let flags = UInt(state << 8)
            guard let e = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: flags),
                                             timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                                             data1: key << 16 | state << 8, data2: -1)?.cgEvent
            else { return "미디어 키 이벤트를 만들 수 없습니다" }
            post(e, flags: CGEventFlags(rawValue: UInt64(flags)))
        }
        return nil
    }

    private func open(_ target: String, _ report: @escaping @Sendable (String?) -> Void) {
        let isPath = target.hasPrefix("/") || target.hasPrefix("~/")
        let path = (target as NSString).expandingTildeInPath
        if isPath, !FileManager.default.fileExists(atPath: path) { return report("열 수 없음: \(target) 이(가) 없습니다") }
        guard let url = isPath ? URL(fileURLWithPath: path) : URL(string: target) else { return report("잘못된 주소: \(target)") }
        let done: (NSRunningApplication?, Error?) -> Void = { _, error in
            report(error.map { "열 수 없음: \(target) (\($0.localizedDescription))" })
        }
        let options = NSWorkspace.OpenConfiguration()
        if isPath, url.pathExtension == "app" {
            NSWorkspace.shared.openApplication(at: url, configuration: options, completionHandler: done)
        } else {
            NSWorkspace.shared.open(url, configuration: options, completionHandler: done)
        }
    }
}

// MARK: - System values

/// Default output device.
private struct Volume {
    private let device: AudioDeviceID

    init?() {
        var id = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = Self.address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr,
              id != kAudioObjectUnknown else { return nil }
        device = id
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput) -> AudioObjectPropertyAddress {
        .init(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    func get() -> Float? {
        var a = Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var settable = DarwinBoolean(false), value: Float32 = 0, size = UInt32(MemoryLayout<Float32>.size)
        guard AudioObjectIsPropertySettable(device, &a, &settable) == noErr, settable.boolValue,
              AudioObjectGetPropertyData(device, &a, 0, nil, &size, &value) == noErr else { return nil }
        return value
    }

    func set(_ value: Float) -> String? {
        var a = Self.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
        var v = value
        let r = AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &v)
        return r == noErr ? nil : "음량을 바꿀 수 없습니다 (\(r))"
    }

    /// Does nothing if the device has no mute switch or it is already off.
    func unmute() -> String? {
        var a = Self.address(kAudioDevicePropertyMute)
        var settable = DarwinBoolean(false), muted: UInt32 = 0, size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectHasProperty(device, &a),
              AudioObjectIsPropertySettable(device, &a, &settable) == noErr, settable.boolValue,
              AudioObjectGetPropertyData(device, &a, 0, nil, &size, &muted) == noErr, muted != 0 else { return nil }
        muted = 0
        let r = AudioObjectSetPropertyData(device, &a, 0, nil, size, &muted)
        return r == noErr ? nil : "음소거를 풀 수 없습니다 (\(r))"
    }
}

/// Built-in display, through DisplayServices loaded at run time.
private struct Brightness {
    private typealias Get = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private static let api: (get: Get, set: Set)? = {
        guard let lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY),
              let get = dlsym(lib, "DisplayServicesGetBrightness"), let set = dlsym(lib, "DisplayServicesSetBrightness")
        else { return nil }
        return (unsafeBitCast(get, to: Get.self), unsafeBitCast(set, to: Set.self))
    }()
    private let display: CGDirectDisplayID
    private let api: (get: Get, set: Set)

    init?() {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), count: UInt32 = 0
        guard let api = Self.api, CGGetOnlineDisplayList(16, &ids, &count) == .success,
              let id = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }) else { return nil }
        display = id
        self.api = api
    }

    func get() -> Float? {
        var v: Float = 0
        return api.get(display, &v) == 0 ? v : nil
    }

    func set(_ value: Float) -> String? {
        let r = api.set(display, value)
        return r == 0 ? nil : "밝기를 바꿀 수 없습니다 (\(r))"
    }
}
