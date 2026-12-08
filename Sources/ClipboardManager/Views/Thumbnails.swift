import AppKit
import ClipCore
import ImageIO
import QuickLookThumbnailing
import SwiftUI

/// Loads and caches small previews for image and file items.
@MainActor
final class Thumbnails: ObservableObject {
    static let shared = Thumbnails()
    @Published private var cache: [UUID: NSImage] = [:]

    func cached(_ item: ClipItem) -> NSImage? { cache[item.id] }

    func load(_ item: ClipItem, store: ClipStore, side: CGFloat = 96) async -> NSImage? {
        if let hit = cache[item.id] { return hit }
        var image: NSImage?
        switch item.kind {
        case .image:
            if let url = store.imageURL(for: item) { image = downsample(url, side: side) }
        case .file:
            if let url = item.fileURLs?.first {
                image = await quickLook(url, side: side) ?? NSWorkspace.shared.icon(forFile: url.path)
            }
        default:
            return nil
        }
        cache[item.id] = image
        return image
    }

    private func downsample(_ url: URL, side: CGFloat) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: side * 2,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    private func quickLook(_ url: URL, side: CGFloat) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: side, height: side), scale: 2, representationTypes: .thumbnail)
        return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
    }
}

/// The square preview at the start of each row. It grows when the row is magnified;
/// enlarged images show in full instead of cropped.
struct ItemThumb: View {
    let item: ClipItem
    var size: CGFloat = 36
    @EnvironmentObject private var store: ClipStore
    @EnvironmentObject private var c: Controller
    @ObservedObject private var thumbnails = Thumbnails.shared
    private var isSnapshot: Bool { c.isSnapshot }
    private var enlarged: Bool { size > 40 }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: min(8 * size / 36, 14), style: .continuous) }

    var body: some View {
        ZStack {
            switch item.kind {
            case .color:
                shape.fill(colorFromHex(item.text ?? "") ?? .gray)
            case .image where item.isGIF && !isSnapshot:
                if let url = store.imageURL(for: item) {
                    AnimatedImage(url: url, fill: !enlarged)
                        .frame(width: size, height: size)
                        .background(enlarged ? Theme.raised : .clear)
                        .clipShape(shape)
                }
            case .link where item.showsGIF && !isSnapshot:
                if let url = store.previewURL(for: item) {
                    AnimatedImage(url: url, fill: !enlarged)
                        .frame(width: size, height: size)
                        .background(enlarged ? Theme.raised : .clear)
                        .clipShape(shape)
                }
            case .link:
                if let url = store.faviconURL(for: item), let icon = NSImage(contentsOf: url) {
                    tile.overlay(Image(nsImage: icon).resizable().interpolation(.high).frame(width: size / 2, height: size / 2)
                        .clipShape(RoundedRectangle(cornerRadius: size / 9, style: .continuous)))
                } else {
                    symbolTile("link")
                }
            case .image, .file:
                if let image = thumbnails.cached(item) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: item.kind == .image && !enlarged ? .fill : .fit)
                        .frame(width: size, height: size)
                        .background(enlarged && item.kind == .image ? Theme.raised : .clear)
                        .clipShape(shape)
                } else {
                    symbolTile(item.kind == .image ? "photo" : "doc")
                }
            case .text: symbolTile("text.alignleft")
            case .code: symbolTile("chevron.left.forwardslash.chevron.right")
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .bottomTrailing) {
            if item.showsGIF {
                Text("GIF").font(.system(size: 7, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .background(Color.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 3))
                    .offset(x: 3, y: 3)
            }
        }
        .task(id: item.id) {
            // Large enough to stay sharp when magnified.
            if item.kind == .image || item.kind == .file { _ = await thumbnails.load(item, store: store, side: 120) }
        }
    }

    private var tile: some View {
        shape.fill(Theme.raised).overlay(shape.strokeBorder(Theme.strokeSubtle))
    }

    private func symbolTile(_ name: String) -> some View {
        tile.overlay(Image(systemName: name).font(.system(size: 13 * size / 36, weight: .medium)).foregroundStyle(Theme.textSecondary))
    }
}

/// Plays an animated GIF. SwiftUI's Image shows only the first frame.
struct AnimatedImage: NSViewRepresentable {
    let url: URL
    var fill = true

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.animates = true
        view.imageScaling = .scaleProportionallyUpOrDown
        view.imageAlignment = .alignCenter
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.wantsLayer = true
        view.layer?.contentsGravity = fill ? .resizeAspectFill : .resizeAspect
        view.image = NSImage(contentsOf: url)
        return view
    }

    func updateNSView(_ view: NSImageView, context: Context) {
        view.layer?.contentsGravity = fill ? .resizeAspectFill : .resizeAspect
    }
}
