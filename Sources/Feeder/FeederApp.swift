import AppKit
import SwiftUI

@main
struct FeederApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra {
            FeedView(model: model, footer: AnyView(MenuFooter()))
                .frame(width: 380, height: 540)
        } label: {
            Image(systemName: model.totalUnread > 0 ? "dot.radiowaves.up.forward" : "dot.radiowaves.left.and.right")
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuFooter: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var keepAwake = KeepAwake.shared

    var body: some View {
        HStack(spacing: 14) {
            Button("Show/Hide Widget") { AppDelegate.shared?.toggleWidget() }
            Button("Refresh") { AppModel.shared.refresh() }
            Button { keepAwake.toggle() } label: {
                Label("Keep Awake", systemImage: keepAwake.isOn ? "cup.and.saucer.fill" : "cup.and.saucer")
            }
            .help(keepAwake.isOn ? "Keep Awake is on: the Mac will not sleep" : "Prevent the Mac from sleeping")
            Spacer()
            Button("Settings…") {
                dismiss()   // closes the menu-bar popover so it doesn't cover Settings
                AppDelegate.shared?.showSettings()
            }
            Button("Quit") { NSApp.terminate(nil) }
        }
        .buttonStyle(.plain)
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AppDelegate?
    private var panel: DesktopPanelController?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        NSApp.setActivationPolicy(.accessory)
        panel = DesktopPanelController(model: AppModel.shared)
        Notifier.shared.setUp()
        AppModel.shared.refresh()
    }

    func toggleWidget() { panel?.toggle() }

    func showWidget() { panel?.show() }

    func showSettings() {
        // Close the menu-bar popover first: it floats above normal windows and would cover Settings.
        for w in NSApp.windows where w !== settingsWindow && String(describing: type(of: w)).contains("MenuBarExtra") {
            w.orderOut(nil)
        }
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: AppModel.shared)))
            w.title = "Feeder Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()
    }
}
