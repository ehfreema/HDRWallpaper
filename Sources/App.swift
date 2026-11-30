import SwiftUI
import AppKit
import ServiceManagement

@main
struct HDRWallpaperApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        MenuBarExtra("HDR Wallpaper", systemImage: "photo") {
            MenuContent()
        }
    }
}

struct MenuContent: View {
    @State private var login = SMAppService.mainApp.status == .enabled

    var body: some View {
        Button("Settings…") { AppDelegate.shared.showSettings() }
            .keyboardShortcut(",")
        Toggle("Open at Login", isOn: $login)
            .onChange(of: login) { _, on in
                if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
            }
        Divider()
        Button("Quit HDR Wallpaper") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static private(set) var shared: AppDelegate!
    let library = Library()
    let desktop = Desktop()
    private var window: NSWindow?

    func applicationDidFinishLaunching(_ n: Notification) {
        AppDelegate.shared = self
        desktop.start()
        if !UserDefaults.standard.bool(forKey: "launched") {
            UserDefaults.standard.set(true, forKey: "launched")
            try? SMAppService.mainApp.register()
            showSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        desktop.fadeOutAll { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func showSettings() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView().environmentObject(library).environmentObject(desktop))
            host.sceneBridgingOptions = [.toolbars, .title]
            let w = NSWindow(contentViewController: host)
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.toolbar = NSToolbar()
            w.toolbarStyle = .unified
            w.setContentSize(NSSize(width: 540, height: 720))
            w.contentMinSize = NSSize(width: 460, height: 420)
            w.isReleasedWhenClosed = false
            w.center()
            w.setFrameAutosaveName("Settings")
            window = w
        }
        library.refresh()
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}
