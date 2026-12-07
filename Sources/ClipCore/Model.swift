import Foundation

public enum ClipKind: String, Codable, CaseIterable, Sendable {
    case text, code, link, color, image, file
}

public struct ClipItem: Codable, Identifiable, Equatable, Sendable {
    public let id: UUID
    public var kind: ClipKind
    /// Text content for text, code, link and color items.
    public var text: String?
    /// Copied files, for file items.
    public var fileURLs: [URL]?
    /// File name of the stored PNG, for image items.
    public var imageName: String?
    /// Text recognized on-device from an image, for search.
    public var recognizedText: String?
    /// File name of stored RTF data, for text copied with formatting.
    public var richTextName: String?
    /// Page title, for link items, fetched after the link is copied.
    public var linkTitle: String?
    /// File name of the site's icon (PNG), for link items.
    public var faviconName: String?
    /// A name the user gave the item, shown instead of its own title.
    public var customTitle: String?
    /// File name of an animated preview, for links to GIF pages such as Tenor or Giphy.
    public var previewName: String?
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    public var byteCount: Int?
    public var sourceBundleID: String?
    public var sourceName: String?
    public var createdAt: Date
    public var pinned: Bool
    /// Stored as optional so older history still loads.
    private var pickedOnScreen: Bool?
    /// A colour picked from the screen with the picker, rather than copied.
    public var picked: Bool {
        get { pickedOnScreen ?? false }
        set { pickedOnScreen = newValue ? true : nil }
    }
    /// Stored as optional so history saved before favorites existed still loads.
    private var favorited: Bool?
    /// Favorites live in their own tab and never expire.
    public var favorite: Bool {
        get { favorited ?? false }
        set { favorited = newValue ? true : nil }
    }
    /// Identifies identical content so copying the same thing twice moves it to the top.
    public var signature: String

    public init(
        id: UUID = UUID(),
        kind: ClipKind,
        text: String? = nil,
        recognizedText: String? = nil,
        fileURLs: [URL]? = nil,
        imageName: String? = nil,
        richTextName: String? = nil,
        linkTitle: String? = nil,
        faviconName: String? = nil,
        previewName: String? = nil,
        pixelWidth: Int? = nil,
        pixelHeight: Int? = nil,
        byteCount: Int? = nil,
        sourceBundleID: String? = nil,
        sourceName: String? = nil,
        createdAt: Date = Date(),
        pinned: Bool = false,
        favorite: Bool = false,
        signature: String
    ) {
        self.id = id
        self.kind = kind
        self.text = text
        self.recognizedText = recognizedText
        self.fileURLs = fileURLs
        self.imageName = imageName
        self.richTextName = richTextName
        self.linkTitle = linkTitle
        self.faviconName = faviconName
        self.previewName = previewName
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.byteCount = byteCount
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.createdAt = createdAt
        self.pinned = pinned
        self.favorited = favorite ? true : nil
        self.signature = signature
    }

    /// The main line shown for the item.
    public var isRenamed: Bool { customTitle?.isEmpty == false }

    public var title: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        switch kind {
        case .link where linkTitle?.isEmpty == false:
            return linkTitle!
        case .text, .code, .link, .color:
            let firstLine = (text ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return firstLine.trimmingCharacters(in: .whitespaces)
        case .image:
            return "Image"
        case .file:
            guard let urls = fileURLs, let first = urls.first else { return "File" }
            return urls.count == 1 ? first.lastPathComponent : "\(first.lastPathComponent) and \(urls.count - 1) more"
        }
    }

    /// True for animated GIFs stored by the app.
    public var isGIF: Bool { imageName?.lowercased().hasSuffix(".gif") == true }

    /// True when the row shows an animated GIF: a copied GIF, or a link to one.
    public var showsGIF: Bool { isGIF || previewName?.lowercased().hasSuffix(".gif") == true }

    /// Text that search matches against.
    public var searchableText: String {
        [customTitle, text, recognizedText, linkTitle, fileURLs?.map(\.lastPathComponent).joined(separator: " "), sourceName]
            .compactMap { $0 }
            .joined(separator: " ")
    }
}

public enum ClipFilter: String, CaseIterable, Identifiable, Sendable {
    case all, text, images, links, colors, files

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .all: "All"
        case .text: "Text"
        case .images: "Images"
        case .links: "Links"
        case .colors: "Colors"
        case .files: "Files"
        }
    }

    public func matches(_ item: ClipItem) -> Bool {
        let kind = item.kind
        switch self {
        case .all: return true
        case .text: return kind == .text || kind == .code
        case .images: return kind == .image
        case .links: return kind == .link
        case .colors: return kind == .color
        case .files: return kind == .file
        }
    }
}
