import AppKit

let label = "local.hdrwallpaper"
let home = FileManager.default.homeDirectoryForCurrentUser
let store = home.appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
let agentPlist = home.appendingPathComponent("Library/LaunchAgents/\(label).plist")

/// launchd starts us at login and whenever the wallpaper changes.
/// We stay running only while an HDR wallpaper is on screen.
func installAgent() {
    let plist: [String: Any] = [
        "Label": label,
        "ProgramArguments": [Bundle.main.executablePath!],
        "AssociatedBundleIdentifiers": [label],
        "RunAtLoad": true,
        "WatchPaths": [store.path],
        "ThrottleInterval": 1,
        "ProcessType": "Interactive",
    ]
    let data = try! PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    let domain = "gui/\(getuid())"
    if (try? Data(contentsOf: agentPlist)) != data {
        launchctl("bootout", "\(domain)/\(label)")
        try? FileManager.default.createDirectory(at: agentPlist.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: agentPlist)
    }
    launchctl("bootstrap", domain, agentPlist.path)
    launchctl("kickstart", "-k", "\(domain)/\(label)")
}

func launchctl(_ args: String...) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try? p.run()
    p.waitUntilExit()
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let desktop = Desktop()

    func applicationDidFinishLaunching(_ n: Notification) {
        desktop.onIdle = { NSApp.terminate(nil) }
        if !desktop.start() { exit(0) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        desktop.fadeOutAll { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

// Opened by the user: hand off to launchd and quit.
guard ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label else {
    installAgent()
    exit(0)
}

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
