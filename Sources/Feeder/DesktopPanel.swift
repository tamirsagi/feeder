import AppKit
import SwiftUI

private final class WidgetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Borderless translucent panel that sits just above the desktop icons.
@MainActor
final class DesktopPanelController {
    static let visibleKey = "widgetVisible"
    private let panel: WidgetPanel
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        let frame = NSRect(x: 0, y: 0, width: 380, height: 520)
        panel = WidgetPanel(contentRect: frame,
                            styleMask: [.borderless, .nonactivatingPanel, .resizable],
                            backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width: 300, height: 320)

        let effect = NSVisualEffectView(frame: frame)
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 18
        effect.layer?.masksToBounds = true
        effect.layer?.borderWidth = 0.5
        effect.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor

        let host = NSHostingView(rootView: FeedView(model: model))
        host.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            host.topAnchor.constraint(equalTo: effect.topAnchor),
            host.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
        ])
        panel.contentView = effect

        // Persists both position and size across launches.
        if !panel.setFrameUsingName("FeederWidget") {
            if let screen = NSScreen.main?.visibleFrame {
                panel.setFrameOrigin(NSPoint(x: screen.maxX - frame.width - 24, y: screen.maxY - frame.height - 24))
            }
        }
        panel.setFrameAutosaveName("FeederWidget")

        UserDefaults.standard.register(defaults: [Self.visibleKey: true])
        if UserDefaults.standard.bool(forKey: Self.visibleKey) { panel.orderFrontRegardless() }
    }

    var isVisible: Bool { panel.isVisible }

    func show() {
        panel.orderFrontRegardless()
        UserDefaults.standard.set(true, forKey: Self.visibleKey)
    }

    func toggle() {
        if panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.orderFrontRegardless()
        }
        UserDefaults.standard.set(panel.isVisible, forKey: Self.visibleKey)
    }
}
