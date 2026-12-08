import AppKit
import ClipCore
import CryptoKit

/// Polls the general pasteboard and turns each new copy into a history item.
@MainActor
final class PasteboardWatcher {
    private let pasteboard = NSPasteboard.general
    private let store: ClipStore
    private let settings: AppSettings
    private var lastChangeCount: Int
    private var timer: Timer?
    private var recognizingImageIDs = Set<UUID>()

    init(store: ClipStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
        lastChangeCount = pasteboard.changeCount
    }

    /// Text saved before a color rule existed, such as a Figma color copied without "#", becomes a color.
    func reclassifyColors() {
        for item in store.items where item.kind == .text {
            if Classifier.kind(forText: item.text ?? "", sourceBundleID: item.sourceBundleID) == .color {
                store.update(item.id) { $0.kind = .color }
            }
        }
    }

    /// GIF links saved before GIF previews existed get one now.
    func backfillGIFPreviews() {
        for item in store.items where item.kind == .link && item.previewName == nil {
            let host = URL(string: item.text ?? "")?.host() ?? ""
            if host.hasSuffix("tenor.com") || host.hasSuffix("giphy.com") { fetchPreview(item.id, again: true) }
        }
    }

    /// Starts OCR for older images when the setting is enabled.
    func backfillImageText() {
        guard settings.recognizeImageText else { return }
        for item in store.items where item.kind == .image && !item.isGIF && item.recognizedText == nil {
            recognizeImageText(item.id)
        }
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    /// Call after the app writes to the pasteboard itself, so that write is not recorded again.
    func ignoreCurrentContents() {
        lastChangeCount = pasteboard.changeCount
    }

    private func poll() {
        guard pasteboard.changeCount != lastChangeCount else { return }
        lastChangeCount = pasteboard.changeCount
        let types = pasteboard.types?.map(\.rawValue) ?? []
        // Password managers mark what they copy as concealed. Never store it.
        guard !Classifier.shouldSkip(types: types) else { return }
        let app = NSWorkspace.shared.frontmostApplication
        if let item = capture(types: types, sourceID: app?.bundleIdentifier, sourceName: app?.localizedName) {
            let id = store.add(item)
            if item.kind == .link { fetchPreview(id) }
            if item.kind == .image { recognizeImageText(id) }
            if settings.copySound { Self.copySound?.play() }
        }
    }

    private func recognizeImageText(_ id: UUID) {
        guard settings.recognizeImageText,
              let item = store.item(id), item.kind == .image, !item.isGIF,
              item.recognizedText == nil,
              let url = store.imageURL(for: item),
              recognizingImageIDs.insert(id).inserted else { return }
        Task { [weak self, store, settings] in
            let text = await Task.detached(priority: .utility) {
                ImageTextRecognizer.recognize(at: url)
            }.value
            guard let self else { return }
            self.recognizingImageIDs.remove(id)
            guard settings.recognizeImageText, let text else { return }
            store.update(id) { $0.recognizedText = text }
        }
    }

    private func capture(types: [String], sourceID: String?, sourceName: String?) -> ClipItem? {
        // Files copied in Finder.
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            guard settings.keepFiles else { return nil }
            let size = urls.compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }.reduce(0, +)
            return ClipItem(kind: .file, fileURLs: urls, byteCount: size, sourceBundleID: sourceID, sourceName: sourceName,
                            signature: "file:" + urls.map(\.path).joined(separator: "|"))
        }

        // Animated GIFs, copied from a browser or Messages. Keep the original bytes so they stay animated.
        if let gif = pasteboard.data(forType: Self.gifType) {
            guard settings.keepImages else { return nil }
            let id = UUID()
            guard let name = try? store.storeFile(gif, id: id, ext: "gif") else { return nil }
            let rep = NSBitmapImageRep(data: gif)
            return ClipItem(id: id, kind: .image, imageName: name, pixelWidth: rep?.pixelsWide, pixelHeight: rep?.pixelsHigh,
                            byteCount: gif.count, sourceBundleID: sourceID, sourceName: sourceName,
                            signature: "img:" + SHA256.hash(data: gif).map { String(format: "%02x", $0) }.joined())
        }

        let string = pasteboard.string(forType: .string)
        let trimmed = string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let hasImage = types.contains(NSPasteboard.PasteboardType.png.rawValue) || types.contains(NSPasteboard.PasteboardType.tiff.rawValue)
        // Word processors attach an image of the text; only treat it as an image when there is no real text.
        let isImage = hasImage && (trimmed.isEmpty || Classifier.isLink(trimmed))

        if isImage, let png = pngData() {
            guard settings.keepImages else { return nil }
            let id = UUID()
            guard let name = try? store.storeFile(png, id: id, ext: "png") else { return nil }
            let rep = NSBitmapImageRep(data: png)
            return ClipItem(id: id, kind: .image, imageName: name, pixelWidth: rep?.pixelsWide, pixelHeight: rep?.pixelsHigh,
                            byteCount: png.count, sourceBundleID: sourceID, sourceName: sourceName,
                            signature: "img:" + SHA256.hash(data: png).map { String(format: "%02x", $0) }.joined())
        }

        guard let string, !trimmed.isEmpty else { return nil }
        let kind = Classifier.kind(forText: string, sourceBundleID: sourceID)
        guard settings.keeps(kind) else { return nil }
        let id = UUID()
        var richName: String?
        if kind == .text, let rtf = pasteboard.data(forType: .rtf) {
            richName = try? store.storeFile(rtf, id: id, ext: "rtf")
        }
        let text = (kind == .link || kind == .color) ? trimmed : string
        return ClipItem(id: id, kind: kind, text: text, richTextName: richName, byteCount: string.utf8.count,
                        sourceBundleID: sourceID, sourceName: sourceName, signature: "txt:" + text)
    }

    /// Loads the page title, site icon and preview image for a link, once.
    func fetchPreview(_ id: UUID, again: Bool = false) {
        guard settings.fetchLinkPreviews, let item = store.item(id), item.linkTitle == nil || again,
              let url = URL(string: item.text ?? ""), ["http", "https"].contains(url.scheme?.lowercased()) else { return }
        Task { [store] in
            let result = await LinkPreview.fetch(url)
            let iconName = result.icon.flatMap { try? store.storeFile($0, id: id, ext: "favicon.png") }
            let previewName = result.preview.flatMap { try? store.storeFile($0, id: id, ext: result.previewExt) }
            store.update(id) {
                $0.linkTitle = result.title ?? ""
                $0.faviconName = iconName
                $0.previewName = previewName ?? $0.previewName
            }
        }
    }

    /// A quiet tick when something new is saved.
    private static let copySound: NSSound? = {
        let sound = NSSound(named: "Purr")
        sound?.volume = 0.25
        return sound
    }()

    static let gifType = NSPasteboard.PasteboardType("com.compuserve.gif")

    private func pngData() -> Data? {
        if let png = pasteboard.data(forType: .png) { return png }
        guard let tiff = pasteboard.data(forType: .tiff), let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
