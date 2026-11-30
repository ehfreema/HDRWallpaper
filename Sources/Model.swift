import AppKit
import ImageIO
import UniformTypeIdentifiers

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

// MARK: - Fill mode (mirrors the native options)

enum FillMode: String, CaseIterable, Identifiable {
    case fill, fit, stretch, center
    var id: Self { self }

    var title: String {
        switch self {
        case .fill: "Fill Screen"
        case .fit: "Fit to Screen"
        case .stretch: "Stretch to Fill Screen"
        case .center: "Center"
        }
    }

    var showsColor: Bool { self == .fit || self == .center }

    init(_ o: [NSWorkspace.DesktopImageOptionKey: Any]) {
        let raw = (o[.imageScaling] as? NSNumber)?.uintValue ?? NSImageScaling.scaleProportionallyUpOrDown.rawValue
        let clip = (o[.allowClipping] as? NSNumber)?.boolValue ?? true
        switch NSImageScaling(rawValue: raw) {
        case .scaleAxesIndependently: self = .stretch
        case .scaleNone: self = .center
        default: self = clip ? .fill : .fit
        }
    }

    var options: [NSWorkspace.DesktopImageOptionKey: Any] {
        let s: NSImageScaling = switch self {
        case .fill, .fit: .scaleProportionallyUpOrDown
        case .stretch: .scaleAxesIndependently
        case .center: .scaleNone
        }
        return [.imageScaling: NSNumber(value: s.rawValue), .allowClipping: NSNumber(value: self == .fill)]
    }
}

// MARK: - Image inspection

enum ImageInfo {
    private struct Key: Hashable { let url: URL; let modified: Date? }
    private static var cache: [Key: (hdr: Bool, still: Bool)] = [:]
    private static let lock = NSLock()

    private static func inspect(_ url: URL) -> (hdr: Bool, still: Bool) {
        let key = Key(url: url, modified: try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        lock.lock(); defer { lock.unlock() }
        if let v = cache[key] { return v }
        var v = (hdr: false, still: true)
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
            v.still = CGImageSourceGetCount(src) == 1
            if CGImageSourceCopyAuxiliaryDataInfoAtIndex(src, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil
                || CGImageSourceCopyAuxiliaryDataInfoAtIndex(src, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil {
                v.hdr = true
            } else if let img = CGImageSourceCreateImageAtIndex(src, 0, nil), let cs = img.colorSpace, CGColorSpaceUsesITUR_2100TF(cs) {
                v.hdr = true
            }
        }
        cache[key] = v
        return v
    }

    /// Gain-map JPEG/HEIC (Apple or ISO 21496-1) or PQ/HLG-encoded image.
    static func isHDR(_ url: URL) -> Bool { inspect(url).hdr }

    /// An HDR still we should draw ourselves — never a system dynamic or aerial wallpaper.
    static func isOverlayable(_ url: URL?) -> Bool {
        guard let url, url.isFileURL else { return false }
        let p = url.path
        if p.hasPrefix("/System/") || p.hasPrefix("/Library/") || p.contains("/com.apple.wallpaper") { return false }
        let v = inspect(url)
        return v.hdr && v.still
    }

    static func thumbnail(_ url: URL, maxPixel: Int = 320) -> NSImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: maxPixel,
              ] as CFDictionary)
        else { return nil }
        return NSImage(cgImage: cg, size: .zero)
    }

    static func images(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.contentTypeKey, .contentModificationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        func date(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        return urls
            .filter { (try? $0.resourceValues(forKeys: [.contentTypeKey]).contentType?.conforms(to: .image)) == true }
            .sorted { date($0) > date($1) }
    }
}

final class Thumbs: @unchecked Sendable {
    static let shared = Thumbs()
    private let cache = NSCache<NSURL, NSImage>()

    func cached(_ url: URL) -> NSImage? { cache.object(forKey: url as NSURL) }

    func load(_ url: URL) async -> NSImage? {
        if let i = cached(url) { return i }
        let i = await Task.detached(priority: .utility) { ImageInfo.thumbnail(url) }.value
        if let i { cache.setObject(i, forKey: url as NSURL) }
        return i
    }
}

// MARK: - Library (Your Photos + folders)

@MainActor final class Library: ObservableObject {
    @Published var photos: [URL] = []
    @Published var folders: [URL] = []
    @Published var folderItems: [URL: [URL]] = [:]
    @Published var hdr: Set<URL> = []

    private let d = UserDefaults.standard

    init() {
        let fm = FileManager.default
        photos = (d.stringArray(forKey: "photos") ?? []).map { URL(fileURLWithPath: $0) }.filter { fm.fileExists(atPath: $0.path) }
        let pictures = fm.homeDirectoryForCurrentUser.appendingPathComponent("Pictures").path
        folders = (d.stringArray(forKey: "folders") ?? [pictures]).map { URL(fileURLWithPath: $0, isDirectory: true) }
        refresh()
    }

    func refresh() {
        let folders = folders, photos = photos
        Task.detached(priority: .userInitiated) {
            var items: [URL: [URL]] = [:]
            for f in folders { items[f] = ImageInfo.images(in: f) }
            let all = Set(items.values.joined()).union(photos)
            let hdr = Set(all.filter(ImageInfo.isHDR)), found = items
            await MainActor.run {
                self.folderItems = found
                self.hdr = hdr
            }
        }
    }

    private func save() {
        d.set(photos.map(\.path), forKey: "photos")
        d.set(folders.map(\.path), forKey: "folders")
    }

    func add(photos new: [URL]) {
        photos.removeAll(where: new.contains)
        photos.insert(contentsOf: new, at: 0)
        save(); refresh()
    }

    func remove(photo: URL) { photos.removeAll { $0 == photo }; save() }

    func add(folder: URL) {
        guard !folders.contains(folder) else { return }
        folders.append(folder); save(); refresh()
    }

    func remove(folder: URL) { folders.removeAll { $0 == folder }; save() }

    func pickPhotos() -> [URL] {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return [] }
        add(photos: p.urls)
        return p.urls
    }

    func pickFolder() {
        let p = NSOpenPanel()
        p.canChooseFiles = false
        p.canChooseDirectories = true
        if p.runModal() == .OK, let u = p.url { add(folder: u) }
    }
}
