import AppKit

/// Mirrors the native wallpaper: draws an HDR copy of it on each screen whose
/// wallpaper is an HDR still. Idle otherwise.
@MainActor final class Desktop {
    /// Called with true while HDR is on screen, false when idle.
    var onActiveChange: (Bool) -> Void = { _ in }
    private(set) var active = false

    private var overlays: [CGDirectDisplayID: OverlayWindow] = [:]
    private var observers: [NSObjectProtocol] = []
    private var storeWatch: DispatchSourceFileSystemObject?

    func start() {
        // macOS rewrites this folder's Index.plist whenever the wallpaper changes.
        let store = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store")
        let fd = open(store.path, O_EVTONLY)
        if fd >= 0 {
            let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            src.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.syncSoon() }
            }
            src.setCancelHandler { close(fd) }
            src.resume()
            storeWatch = src
        }

        let ws = NSWorkspace.shared.notificationCenter
        let events: [(NotificationCenter, Notification.Name)] = [
            (.default, NSApplication.didChangeScreenParametersNotification),
            (ws, NSWorkspace.activeSpaceDidChangeNotification),
            (ws, NSWorkspace.didWakeNotification),
        ]
        observers = events.map { center, name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncSoon() }
            }
        }
        sync()
    }

    /// The store can land slightly before NSWorkspace reports the new wallpaper.
    private func syncSoon() {
        sync()
        for delay in [0.2, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated { self?.sync() }
            }
        }
    }

    private func sync() {
        let ws = NSWorkspace.shared
        let screens = NSScreen.screens
        for screen in screens {
            let id = screen.displayID
            let url = ws.desktopImageURL(for: screen)
            guard screen.maximumPotentialExtendedDynamicRangeColorComponentValue > 1,
                  ImageInfo.isOverlayable(url), let url
            else {
                overlays[id]?.hide()
                continue
            }
            let o = ws.desktopImageOptions(for: screen) ?? [:]
            let w = overlays[id] ?? OverlayWindow(screen: screen)
            overlays[id] = w
            if w.frame != screen.frame { w.setFrame(screen.frame, display: true) }
            w.show(url: url, mode: FillMode(o), color: o[.fillColor] as? NSColor ?? .black)
        }
        for (id, w) in overlays where !screens.contains(where: { $0.displayID == id }) {
            w.orderOut(nil)
            overlays[id] = nil
        }

        let now = overlays.values.contains(where: \.isShowing)
        if now != active {
            active = now
            onActiveChange(now)
        }
    }

    /// Fades HDR out on quit so the switch back to the SDR wallpaper is seamless.
    func fadeOutAll(_ done: @escaping @MainActor () -> Void) {
        let visible = overlays.values.filter(\.isVisible)
        guard !visible.isEmpty else { return done() }
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.3
            visible.forEach { $0.animator().alphaValue = 0 }
        }, completionHandler: { MainActor.assumeIsolated { done() } })
    }
}

// MARK: - Overlay window

final class OverlayWindow: NSWindow {
    private let wall = WallView()
    private var shownURL: URL?

    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)))
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        alphaValue = 0
        contentView = wall
        setFrame(screen.frame, display: false)
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private var target: CGFloat = 0
    var isShowing: Bool { target == 1 }

    func show(url: URL, mode: FillMode, color: NSColor) {
        let appearing = target == 0
        if url != shownURL {
            shownURL = url
            wall.show(NSImage(contentsOf: url), mode: mode, color: color, animated: !appearing)
        } else {
            wall.update(mode: mode, color: color)
        }
        guard appearing else { return }
        target = 1
        orderFront(nil)
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.5
            animator().alphaValue = 1
        }
    }

    func hide() {
        guard target == 1 else { return }
        target = 0
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = 0.5
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.target == 0 else { return }
            self.orderOut(nil)
            self.shownURL = nil
            self.wall.show(nil, mode: .fill, color: .clear, animated: false)
        })
    }
}

// MARK: - HDR image view with native fill modes + crossfade

final class WallView: NSView {
    private var imageView: NSImageView?
    private var mode: FillMode = .fill
    private var color: NSColor = .black

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(mode: FillMode, color: NSColor) {
        self.mode = mode
        self.color = color
        layer?.backgroundColor = mode.showsColor ? color.cgColor : NSColor.clear.cgColor
        needsLayout = true
    }

    func show(_ image: NSImage?, mode: FillMode, color: NSColor, animated: Bool) {
        update(mode: mode, color: color)
        let old = imageView
        guard let image else {
            old?.removeFromSuperview()
            imageView = nil
            return
        }
        let iv = NSImageView()
        iv.image = image
        iv.imageScaling = .scaleAxesIndependently
        iv.preferredImageDynamicRange = .high
        iv.frame = rect(for: image)
        iv.alphaValue = animated ? 0 : 1
        addSubview(iv)
        imageView = iv
        if animated {
            NSAnimationContext.runAnimationGroup({ c in
                c.duration = 0.5
                iv.animator().alphaValue = 1
            }, completionHandler: { old?.removeFromSuperview() })
        } else {
            old?.removeFromSuperview()
        }
    }

    override func layout() {
        super.layout()
        if let iv = imageView, let img = iv.image { iv.frame = rect(for: img) }
    }

    private func rect(for image: NSImage) -> NSRect {
        let b = bounds
        let rep = image.representations.first
        let px = NSSize(width: CGFloat(rep?.pixelsWide ?? Int(image.size.width)), height: CGFloat(rep?.pixelsHigh ?? Int(image.size.height)))
        guard px.width > 0, px.height > 0 else { return b }
        let size: NSSize
        switch mode {
        case .stretch:
            return b
        case .center:
            let scale = window?.backingScaleFactor ?? 2
            size = NSSize(width: px.width / scale, height: px.height / scale)
        case .fill, .fit:
            let kx = b.width / px.width, ky = b.height / px.height
            let k = mode == .fill ? max(kx, ky) : min(kx, ky)
            size = NSSize(width: px.width * k, height: px.height * k)
        }
        return NSRect(x: b.midX - size.width / 2, y: b.midY - size.height / 2, width: size.width, height: size.height).integral
    }
}
