import AppKit
import CMultitouch

/// Prints raw trackpad contacts to the terminal. Uses no event tap, asks for no permission,
/// posts nothing and saves nothing.
func probe(seconds: Double) -> Int32 {
    setbuf(stdout, nil)
    var frames = 0
    touchFrameHandler = { touches in
        frames += 1
        guard frames == 1 || (!touches.isEmpty && frames % 10 == 0) else { return }
        let list = touches.map { String(format: "id=%d state=%d x=%.3f y=%.3f", $0.pathIndex, $0.state, $0.normalized.pos.x, $0.normalized.pos.y) }
        print("frame \(frames) main=\(Thread.isMainThread) contacts=\(touches.count) \(list.joined(separator: " | "))")
    }
    let touch = TouchInput()
    if let error = touch.start(haptics: false) {
        print("error: \(error)")
        return 1
    }
    print("started alive=\(touch.isAlive) stride=\(MemoryLayout<MTTouch>.stride), \(Int(seconds))s")
    RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    print("alive=\(touch.isAlive)")
    touch.stop()
    print("stopped frames=\(frames)")
    return 0
}

let arguments = CommandLine.arguments
if let i = arguments.firstIndex(of: "--probe") {
    let seconds = arguments.indices.contains(i + 1) ? Double(arguments[i + 1]) ?? 10 : 10
    exit(probe(seconds: seconds))
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
