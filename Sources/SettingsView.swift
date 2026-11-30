import SwiftUI
import AppKit

private let thumbSize = CGSize(width: 108, height: 71)

struct Route: Hashable {
    let title: String
    let items: [URL]
    let addTile: Bool
}

struct SettingsView: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desktop

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Header()
                        .padding(16)
                    Divider()
                    Row(title: "Your Photos", items: lib.photos, addTile: true)
                    ForEach(lib.folders, id: \.self) { f in
                        Row(title: f.lastPathComponent, items: lib.folderItems[f] ?? [], addTile: false)
                            .contextMenu {
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([f]) }
                                Button("Remove Folder") { lib.remove(folder: f) }
                            }
                    }
                    HStack {
                        Spacer()
                        Button("Add Folder…") { lib.pickFolder() }
                    }
                    .padding(20)
                }
            }
            .navigationTitle("HDR Wallpaper")
            .navigationDestination(for: Route.self) { AllView(route: $0) }
        }
    }
}

// MARK: - Header (preview, display, fill mode)

struct Header: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desktop

    var body: some View {
        let st = desk.current
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 8) {
                HDRPreview(url: st?.url)
                    .frame(width: 160, height: 100)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .dropDestination(for: URL.self) { urls, _ in
                        let imgs = urls.filter { $0.isFileURL }
                        guard let first = imgs.first else { return false }
                        lib.add(photos: imgs)
                        desk.set(first)
                        return true
                    }
                if desk.screens.count > 1 {
                    Picker("", selection: $desk.selected) {
                        ForEach(desk.screens) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .frame(width: 160)
                }
            }

            Form {
                LabeledContent(st?.url?.deletingPathExtension().lastPathComponent ?? "") {
                    HStack(spacing: 8) {
                        if let st, st.mode.showsColor {
                            ColorPicker("", selection: Binding(
                                get: { Color(nsColor: st.color) },
                                set: { desk.set(color: NSColor($0)) }
                            ), supportsOpacity: false)
                            .labelsHidden()
                        }
                        Picker("", selection: Binding(
                            get: { st?.mode ?? .fill },
                            set: { desk.set(mode: $0) }
                        )) {
                            ForEach(FillMode.allCases) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                }
                .lineLimit(1)
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .scrollContentBackground(.hidden)
            .frame(height: 82)
            .padding(.top, -20)
            .padding(.horizontal, -20)
        }
    }
}

struct HDRPreview: NSViewRepresentable {
    let url: URL?

    final class Coordinator { var url: URL? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WallView { WallView() }

    func updateNSView(_ v: WallView, context: Context) {
        guard context.coordinator.url != url else { return }
        let animated = context.coordinator.url != nil
        context.coordinator.url = url
        v.show(url.flatMap { NSImage(contentsOf: $0) }, mode: .fill, color: .clear, animated: animated)
    }
}

// MARK: - Sections

struct Row: View {
    let title: String
    let items: [URL]
    let addTile: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                if items.count > 4 {
                    NavigationLink("Show All (\(items.count))", value: Route(title: title, items: items, addTile: addTile))
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    if addTile { AddTile() }
                    ForEach(items.prefix(40), id: \.self) { Thumb(url: $0) }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 4)
            }
        }
        .padding(.top, 22)
        .padding(.bottom, 6)
    }
}

struct AllView: View {
    @EnvironmentObject var lib: Library
    let route: Route

    var body: some View {
        // Re-read live items for Your Photos so removals/additions show up.
        let items = route.addTile ? lib.photos : route.items
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: thumbSize.width, maximum: thumbSize.width), spacing: 14)], spacing: 14) {
                if route.addTile { AddTile() }
                ForEach(items, id: \.self) { Thumb(url: $0) }
            }
            .padding(20)
        }
        .navigationTitle(route.title)
    }
}

struct AddTile: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desktop

    var body: some View {
        Button {
            if let first = lib.pickPhotos().first { desk.set(first) }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "photo.badge.plus")
                    .font(.system(size: 22))
                Text("Add Photo…")
                    .font(.system(size: 11))
            }
            .foregroundStyle(.secondary)
            .frame(width: thumbSize.width, height: thumbSize.height)
            .background(.quinary, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct Thumb: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var desk: Desktop
    let url: URL
    @State private var image: NSImage?

    var body: some View {
        let selected = desk.current?.url?.standardizedFileURL == url.standardizedFileURL
        Button { desk.set(url) } label: {
            ZStack {
                Rectangle().fill(.quinary)
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                }
            }
            .frame(width: thumbSize.width, height: thumbSize.height)
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if lib.hdr.contains(url) {
                    Text("HDR")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4).padding(.vertical, 2)
                        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 3))
                        .padding(5)
                }
            }
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.secondary, lineWidth: 2.5)
                        .padding(-4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(url.deletingPathExtension().lastPathComponent)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            if lib.photos.contains(url) {
                Button("Remove") { lib.remove(photo: url) }
            }
        }
        .task(id: url) {
            image = Thumbs.shared.cached(url)
            if image == nil { image = await Thumbs.shared.load(url) }
        }
    }
}
