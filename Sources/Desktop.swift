import AppKit

/// Source of truth is the native macOS wallpaper. We read it, write it through the
/// public API, and only draw an HDR overlay when the native choice is an HDR still.
@MainActor final class Desktop: ObservableObject {
    struct State: Equatable {
        var url: URL?
        var mode: FillMode
        var color: NSColor
    }

    struct Screen: Identifiable, Equatable {
        let id: CGDirectDisplayID
        let name: String
    }

    @Published private(set) var states: [CGDirectDisplayID: State] = [:]
    @Published private(set) var screens: [Screen] = []
    @Published var selected: CGDirectDisplayID = CGMainDisplayID()

    private var overlays: [CGDirectDisplayID: OverlayWindow] = [:]
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    var current: State? { states[selected] }

    func start() {
        poll()
        // There is no public "wallpaper changed" notification, so poll cheaply.
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        t.tolerance = 0.25
        RunLoop.main.add(t, forMode: .common)
        timer = t

        let ws = NSWorkspace.shared.notificationCenter
        let events: [(NotificationCenter, Notification.Name)] = [
            (.default, NSApplication.didChangeScreenParametersNotification),
            (ws, NSWorkspace.activeSpaceDidChangeNotification),
            (ws, NSWorkspace.didWakeNotification),
        ]
        observers = events.map { center, name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.poll() }
            }
        }
    }

    func poll() {
        let ws = NSWorkspace.shared
        var s: [CGDirectDisplayID: State] = [:]
        for screen in NSScreen.screens {
            let o = ws.desktopImageOptions(for: screen) ?? [:]
            s[screen.displayID] = State(url: ws.desktopImageURL(for: screen), mode: FillMode(o), color: o[.fillColor] as? NSColor ?? .black)
        }
        let sc = NSScreen.screens.map { Screen(id: $0.displayID, name: $0.localizedName) }
        if sc != screens { screens = sc }
        if !sc.contains(where: { $0.id == selected }) { selected = sc.first?.id ?? CGMainDisplayID() }
        if s != states { states = s }
        syncOverlays()
    }

    // MARK: Writing through the native API

    private func write(_ url: URL, _ mode: FillMode, _ color: NSColor) {
        guard let screen = NSScreen.screens.first(where: { $0.displayID == selected }) else { return }
        var o = mode.options
        o[.fillColor] = color
        try? NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: o)
        poll()
    }

    func set(_ url: URL) { write(url, current?.mode ?? .fill, current?.color ?? .black) }

    func set(mode: FillMode) {
        guard let c = current, let u = c.url else { return }
        write(u, mode, c.color)
    }

    func set(color: NSColor) {
        guard let c = current, let u = c.url else { return }
        write(u, c.mode, color)
    }

    // MARK: Overlays

    private func syncOverlays() {
        let screens = NSScreen.screens
        for screen in screens {
            let id = screen.displayID
            let st = states[id]
            let show = screen.maximumPotentialExtendedDynamicRangeColorComponentValue > 1 && ImageInfo.isOverlayable(st?.url)
            if show, let st, let url = st.url {
                let w = overlays[id] ?? {
                    let w = OverlayWindow(screen: screen)
                    overlays[id] = w
                    return w
                }()
                if w.frame != screen.frame { w.setFrame(screen.frame, display: true) }
                w.show(url: url, mode: st.mode, color: st.color)
            } else {
                overlays[id]?.hide()
            }
        }
        for (id, w) in overlays where !screens.contains(where: { $0.displayID == id }) {
            w.orderOut(nil)
            overlays[id] = nil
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
