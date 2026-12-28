import AppKit
import CMultitouch
import PadDeckCore

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Things the menu reports, in display order.
    private enum Problem: Int, CaseIterable { case permission, tap, touch, pointer, config, haptic }
    private var problems: [Problem: String] = [:]
    private var failures: [(source: Actions.Source, message: String)] = []

    private let host = EngineHost(config: .default)
    private lazy var tap = EventTap(host: host)
    private let touch = TouchInput()
    private let actions = Actions()
    private let hud = HUD()
    private let configFile = ConfigFile(url: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/PadDeck/config.json"))
    private var statusItem: NSStatusItem!
    private var asleep = false
    private var wakeWork: DispatchWorkItem?
    private var tapFailures = 0
    private var signals: [DispatchSourceSignal] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        host.pointer.onError = { [weak self] m in self?.set(.pointer, m) }
        host.pointer.forceRelease()
        connect()
        observeSystem()

        configFile.createIfMissing()
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        tick()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        rebuildMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        host.pointer.shutdown()
        tap.stop()
        touch.stop()
    }

    // MARK: wiring

    private func connect() {
        let host = host, actions = actions, touch = touch, hud = hud, tap = tap
        actions.report = { [weak self] source, m in self?.setFailure(source, m) }
        actions.onValue = { side, v in DispatchQueue.main.async { hud.value(side, v) } }
        host.onPermissionLost = {
            host.send(.tapLost)
            tap.stop()
        }
        touchFrameHandler = { touches in
            // 3 = MakeTouch, 4 = Touching. Hovering and lifting contacts do not count as down.
            host.send(.frame(touches.filter { $0.state == 3 || $0.state == 4 }.map {
                Contact(id: Int($0.pathIndex), p: Point(Double($0.normalized.pos.x), Double($0.normalized.pos.y)))
            }))
        }
        let haptic: (Config) -> Void = { [weak self] config in
            self?.set(.haptic, !config.haptics || touch.haptic() ? nil : "햅틱을 사용할 수 없습니다")
        }
        host.onEffects = { effects, config in
            for effect in effects {
                switch effect {
                case .syncPointer: break
                case .showHUD: DispatchQueue.main.async { hud.show(config) }
                case .hideHUD: DispatchQueue.main.async { hud.hide() }
                case .highlight(let zone): DispatchQueue.main.async { hud.highlight(zone) }
                case .sliderBegin(let side):
                    actions.queue.async { actions.sliderBegin(side, side == .left ? config.left : config.right) }
                case .sliderStep(let side, let n):
                    actions.queue.async {
                        if actions.sliderStep(side, side == .left ? config.left : config.right, n) { haptic(config) }
                    }
                case .run(let action):
                    actions.queue.async { haptic(config); actions.run(action) }
                case .shape(let points, let duration):
                    actions.queue.async {
                        let name = ShapeRecognizer(shapes: config.shapes, threshold: config.shapeThreshold)
                            .match(points, duration: duration)
                        DispatchQueue.main.async { hud.message(name ?? "인식 안 됨") }
                        guard let shape = config.shapes.first(where: { $0.name == name }) else { return }
                        haptic(config)
                        actions.run(shape.action)
                    }
                }
            }
        }
    }

    private func observeSystem() {
        let host = host
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: nil) { _ in host.reset() }
        ws.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: nil) { _ in
            host.send(.block(.sessionInactive))
        }
        ws.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: nil) { _ in
            host.send(.unblock(.sessionInactive))
        }
        // AppKit holds these back while an app is inactive, which this one always is, unless told otherwise.
        let distributed = DistributedNotificationCenter.default()
        distributed.addObserver(self, selector: #selector(screenLocked), name: .init("com.apple.screenIsLocked"),
                                object: nil, suspensionBehavior: .deliverImmediately)
        distributed.addObserver(self, selector: #selector(screenUnlocked), name: .init("com.apple.screenIsUnlocked"),
                                object: nil, suspensionBehavior: .deliverImmediately)
        ws.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)

        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            // Not on the main queue, so the pointer is freed even if the main thread is stuck.
            let s = DispatchSource.makeSignalSource(signal: number, queue: .global(qos: .userInteractive))
            s.setEventHandler { host.pointer.shutdown(); exit(0) }
            s.resume()
            signals.append(s)
        }
    }

    @objc private func screenLocked() { host.send(.block(.locked)) }
    @objc private func screenUnlocked() { host.send(.unblock(.locked)) }

    @objc private func willSleep() {
        wakeWork?.cancel()
        asleep = true
        host.send(.block(.asleep))
        stopTouch()
    }

    @objc private func didWake() {
        host.send(.unblock(.asleep))
        // The trackpad needs a moment. Restart it even if it still looks alive; `tick` retries on failure.
        wakeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            asleep = false
            stopTouch()
            tick()
        }
        wakeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }

    private func stopTouch() {
        host.reset()
        touch.stop()
        host.send(.frame([]))
    }

    /// Once a second: permission, tap, trackpad, tap-to-click setting, config file.
    private func tick() {
        host.pointer.sync()     // retries a release that failed
        let trusted = AXIsProcessTrusted()
        set(.permission, trusted ? nil : "손쉬운 사용 권한 필요: 시스템 설정 > 개인정보 보호 및 보안 > 손쉬운 사용")
        if !trusted {
            host.send(.tapLost)
            tap.stop()
            tapFailures = 0
            set(.tap, nil)
        } else if tap.isRunning {
            tapFailures = 0
            set(.tap, nil)
        } else {
            host.send(.tapLost)
            // Counted even if it starts, since it may be switched off again before the next check.
            _ = tap.start()
            tapFailures += 1
            if tapFailures >= 3 { set(.tap, "입력 이벤트를 받을 수 없습니다. 손쉬운 사용 권한을 껐다 켜 보세요") }
        }
        if !asleep, !touch.isAlive {
            stopTouch()
            set(.touch, touch.start(haptics: true))
        }
        let domain = "com.apple.AppleMultitouchTrackpad" as CFString
        CFPreferencesAppSynchronize(domain)
        host.update(tapToClick: CFPreferencesGetAppBooleanValue("Clicking" as CFString, domain, nil))

        switch configFile.loadIfChanged() {
        case .success(let c): 
            host.update(config: c)
            set(.config, nil)
            if !c.haptics { set(.haptic, nil) }
            // Old failures may belong to actions that no longer exist.
            if !failures.isEmpty { failures = []; rebuildMenu() }
        case .failure(let e): set(.config, "config.json \(e)")
        case nil: break
        }
    }

    // MARK: menu

    nonisolated private func set(_ problem: Problem, _ message: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, problems[problem] != message else { return }
            problems[problem] = message
            rebuildMenu()
        }
    }

    nonisolated private func setFailure(_ source: Actions.Source, _ message: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, failures.first(where: { $0.source == source })?.message != message else { return }
            failures.removeAll { $0.source == source }
            if let message { failures.append((source, message)) }
            rebuildMenu()
        }
    }

    private func rebuildMenu() {
        let messages = Problem.allCases.compactMap { problems[$0] } + failures.map(\.message)
        let symbol = messages.isEmpty ? "rectangle.and.hand.point.up.left" : "exclamationmark.triangle"
        statusItem.button?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "PadDeck")
        if statusItem.button?.image == nil { statusItem.button?.title = "PadDeck" }

        let menu = NSMenu()
        func add(_ title: String, _ action: Selector? = nil, _ key: String = "") {
            let item = NSMenuItem(title: title.count > 120 ? title.prefix(120) + "…" : title, action: action, keyEquivalent: key)
            item.toolTip = title.count > 120 ? title : nil
            menu.addItem(item)
        }
        if messages.isEmpty { add("PadDeck 준비됨") }
        for m in messages { add("⚠︎ " + m) }
        menu.addItem(.separator())
        add("설정 파일 열기", #selector(openConfig))
        add("종료", #selector(NSApplication.terminate(_:)), "q")
        menu.items.first { $0.action == #selector(openConfig) }?.target = self
        statusItem.menu = menu
    }

    @objc private func openConfig() {
        NSWorkspace.shared.open(configFile.url, configuration: .init()) { [weak self] _, error in
            self?.setFailure(.openConfig, error.map { "설정 파일을 열 수 없습니다: \($0.localizedDescription)" })
        }
    }
}
