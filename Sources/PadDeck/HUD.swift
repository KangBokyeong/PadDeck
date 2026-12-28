import AppKit
import PadDeckCore

/// Click-through picture of the pad at the bottom of the screen.
@MainActor final class HUD {
    private let view = PadView(frame: NSRect(x: 0, y: 0, width: 390, height: 240))
    private lazy var panel: NSPanel = {
        let p = NSPanel(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.contentView = view
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = true
        p.hidesOnDeactivate = false
        p.level = .statusBar
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        return p
    }()
    private var pending: DispatchWorkItem?

    /// Appears after a short delay so an ordinary shortcut does not flash it.
    func show(_ config: Config) {
        hide()
        guard config.hud else { return }
        view.reset(config)
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let mouse = NSEvent.mouseLocation
            guard let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame else { return }
            panel.setFrameOrigin(NSPoint(x: area.midX - view.frame.width / 2, y: area.minY + 60))
            panel.orderFrontRegardless()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    func hide() {
        pending?.cancel()
        pending = nil
        panel.orderOut(nil)
    }

    func highlight(_ zone: Zone?) { view.highlighted = zone; view.needsDisplay = true }
    func value(_ side: Side, _ v: Double) { view.values[side == .left ? 0 : 1] = v; view.needsDisplay = true }
    func message(_ text: String) { view.message = text; view.needsDisplay = true }
}

private final class PadView: NSView {
    var config = Config.default
    var highlighted: Zone?
    var values: [Double?] = [nil, nil]
    var message = ""

    func reset(_ c: Config) {
        config = c
        highlighted = nil
        values = [nil, nil]
        message = ""
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 18, yRadius: 18).fill()
        let pad = bounds.insetBy(dx: 10, dy: 10)
        let topHeight = pad.height * config.zones.topHeight
        let side = pad.width * config.zones.sideWidth
        let count = CGFloat(config.buttons.count)

        for (i, b) in config.buttons.enumerated() {
            let cell = NSRect(x: pad.minX + pad.width * CGFloat(i) / count, y: pad.maxY - topHeight,
                              width: pad.width / count, height: topHeight)
            fill(cell, highlighted == .button(i) ? .controlAccentColor : NSColor.white.withAlphaComponent(0.14))
            text(b.label, in: cell)
        }
        for (i, slider) in [config.left, config.right].enumerated() where slider.kind != .none {
            let cell = NSRect(x: i == 0 ? pad.minX : pad.maxX - side, y: pad.minY, width: side, height: pad.height - topHeight)
            fill(cell, NSColor.white.withAlphaComponent(0.14))
            var label = switch slider.kind {
            case .volume: "음량"
            case .brightness: "밝기"
            case .scroll: "스크롤"
            case .none: ""
            }
            if let v = values[i] {
                fill(NSRect(x: cell.minX, y: cell.minY, width: cell.width, height: cell.height * v),
                     .controlAccentColor.withAlphaComponent(0.8))
                label = "\(Int((v * 100).rounded()))%"
            }
            text(label, in: cell)
        }
        text(message, in: NSRect(x: pad.minX + side, y: pad.minY, width: pad.width - 2 * side, height: pad.height - topHeight), size: 20)
    }

    private func fill(_ r: NSRect, _ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: r.insetBy(dx: 2, dy: 2), xRadius: 8, yRadius: 8).fill()
    }

    private func text(_ s: String, in r: NSRect, size: CGFloat = 12) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineBreakMode = .byTruncatingTail
        let a = NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.white, .paragraphStyle: style,
        ])
        let h = a.size().height
        a.draw(with: NSRect(x: r.minX + 2, y: r.midY - h / 2, width: r.width - 4, height: h), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }
}
