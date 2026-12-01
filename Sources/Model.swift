import AppKit
import ImageIO

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

/// The native wallpaper fill mode, read from `NSWorkspace.desktopImageOptions`.
enum FillMode {
    case fill, fit, stretch, center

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
}

enum ImageInfo {
    private struct Key: Hashable { let url: URL; let modified: Date? }
    private static var cache: [Key: Bool] = [:]

    /// An HDR still we should draw ourselves: a gain-map image (Apple or ISO 21496-1)
    /// or a PQ/HLG image. Never a system dynamic or aerial wallpaper.
    static func isOverlayable(_ url: URL?) -> Bool {
        guard let url, url.isFileURL else { return false }
        let p = url.path
        if p.hasPrefix("/System/") || p.hasPrefix("/Library/") || p.contains("/com.apple.wallpaper") { return false }

        let key = Key(url: url, modified: try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        if let v = cache[key] { return v }

        var v = false
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) == 1 {
            if CGImageSourceCopyAuxiliaryDataInfoAtIndex(src, 0, kCGImageAuxiliaryDataTypeISOGainMap) != nil
                || CGImageSourceCopyAuxiliaryDataInfoAtIndex(src, 0, kCGImageAuxiliaryDataTypeHDRGainMap) != nil {
                v = true
            } else if let img = CGImageSourceCreateImageAtIndex(src, 0, nil), let cs = img.colorSpace {
                v = CGColorSpaceUsesITUR_2100TF(cs)
            }
        }
        cache[key] = v
        return v
    }
}
