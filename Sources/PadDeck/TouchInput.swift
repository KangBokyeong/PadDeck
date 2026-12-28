import CMultitouch
import Foundation
import IOKit

/// The private framework's callback carries no context pointer, so the handler is global.
/// Set once before the device starts. Called on a framework thread; the buffer is only valid during the call.
nonisolated(unsafe) var touchFrameHandler: ((UnsafeBufferPointer<MTTouch>) -> Void)?

private let frameCallback: MTFrameCallback = { _, touches, count, _, _ in
    touchFrameHandler?(UnsafeBufferPointer(start: touches, count: touches == nil ? 0 : Int(max(count, 0))))
    return 0
}

/// Built-in trackpad through MultitouchSupport, loaded at run time.
/// Start and stop on the main thread; `haptic` may be called from any thread.
final class TouchInput: @unchecked Sendable {
    private typealias Device = UnsafeMutableRawPointer
    private struct API {
        let createList: @convention(c) () -> Unmanaged<CFArray>?
        let isBuiltIn: @convention(c) (Device) -> Bool
        let register: @convention(c) (Device, MTFrameCallback) -> Void
        let unregister: @convention(c) (Device, MTFrameCallback) -> Void
        let start: @convention(c) (Device, Int32) -> Int32
        let stop: @convention(c) (Device) -> Int32
        let isRunning: @convention(c) (Device) -> Bool
        let service: @convention(c) (Device) -> io_service_t
        let deviceID: @convention(c) (Device, UnsafeMutablePointer<UInt64>) -> Int32
        let createActuator: @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
        let openActuator: @convention(c) (CFTypeRef) -> Int32
        let closeActuator: @convention(c) (CFTypeRef) -> Int32
        let actuate: @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32

        init?() {
            let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
            guard let lib = dlopen(path, RTLD_LAZY) else { return nil }
            func sym<T>(_ name: String) -> T? { dlsym(lib, name).map { unsafeBitCast($0, to: T.self) } }
            guard let createList: @convention(c) () -> Unmanaged<CFArray>? = sym("MTDeviceCreateList"),
                  let isBuiltIn: @convention(c) (Device) -> Bool = sym("MTDeviceIsBuiltIn"),
                  let register: @convention(c) (Device, MTFrameCallback) -> Void = sym("MTRegisterContactFrameCallback"),
                  let unregister: @convention(c) (Device, MTFrameCallback) -> Void = sym("MTUnregisterContactFrameCallback"),
                  let start: @convention(c) (Device, Int32) -> Int32 = sym("MTDeviceStart"),
                  let stop: @convention(c) (Device) -> Int32 = sym("MTDeviceStop"),
                  let isRunning: @convention(c) (Device) -> Bool = sym("MTDeviceIsRunning"),
                  let service: @convention(c) (Device) -> io_service_t = sym("MTDeviceGetService"),
                  let deviceID: @convention(c) (Device, UnsafeMutablePointer<UInt64>) -> Int32 = sym("MTDeviceGetDeviceID"),
                  let createActuator: @convention(c) (UInt64) -> Unmanaged<CFTypeRef>? = sym("MTActuatorCreateFromDeviceID"),
                  let openActuator: @convention(c) (CFTypeRef) -> Int32 = sym("MTActuatorOpen"),
                  let closeActuator: @convention(c) (CFTypeRef) -> Int32 = sym("MTActuatorClose"),
                  let actuate: @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> Int32 = sym("MTActuatorActuate")
            else { return nil }
            self.createList = createList; self.isBuiltIn = isBuiltIn
            self.register = register; self.unregister = unregister
            self.start = start; self.stop = stop; self.isRunning = isRunning; self.service = service; self.deviceID = deviceID
            self.createActuator = createActuator; self.openActuator = openActuator
            self.closeActuator = closeActuator; self.actuate = actuate
        }
    }

    /// Feedback pattern. Tune by feel; other known values are 1...6, 15, 16.
    private static let hapticID: Int32 = 3

    private let api = API()
    private var devices: CFArray?       // keeps the device alive while it runs
    private var device: Device?
    private let actuatorLock = NSLock()
    private var actuator: CFTypeRef?

    /// Returns a message on failure.
    func start(haptics: Bool) -> String? {
        stop()
        guard let api else { return "MultitouchSupport를 불러올 수 없습니다" }
        guard let list = api.createList()?.takeRetainedValue() else { return "트랙패드를 찾을 수 없습니다" }
        let found = (0..<CFArrayGetCount(list)).lazy
            .compactMap { CFArrayGetValueAtIndex(list, $0).map(UnsafeMutableRawPointer.init(mutating:)) }
            .first { api.isBuiltIn($0) }
        guard let found else { return "내장 트랙패드를 찾을 수 없습니다" }
        api.register(found, frameCallback)
        let result = api.start(found, 0)
        guard result == 0 else {
            api.unregister(found, frameCallback)
            return "트랙패드 입력을 시작할 수 없습니다 (\(result))"
        }
        devices = list
        device = found
        if haptics { openActuator(api, found) }
        return nil
    }

    /// Never call from the frame callback.
    func stop() {
        guard let api, let device else { return }
        api.unregister(device, frameCallback)
        _ = api.stop(device)
        self.device = nil
        devices = nil
        actuatorLock.withLock {
            if let actuator { _ = api.closeActuator(actuator) }
            actuator = nil
        }
    }

    /// Running, and still present in the IOKit registry. (MTDeviceIsAlive reports false here even while
    /// frames arrive, and MTDeviceIsRunning alone is only a local flag.)
    var isAlive: Bool {
        guard let api, let device else { return false }
        return api.isRunning(device) && IORegistryEntryInPlane(api.service(device), kIOServicePlane) != 0
    }

    private func openActuator(_ api: API, _ device: Device) {
        var id: UInt64 = 0
        guard api.deviceID(device, &id) == 0, let a = api.createActuator(id)?.takeRetainedValue(),
              api.openActuator(a) == 0 else { return }
        actuatorLock.withLock { actuator = a }
    }

    /// Returns false if no feedback could be produced.
    func haptic() -> Bool {
        actuatorLock.withLock {
            guard let api, let actuator else { return false }
            return api.actuate(actuator, Self.hapticID, 0, 0, 0) == 0
        }
    }
}
