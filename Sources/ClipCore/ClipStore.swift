import Combine
import Foundation

/// The history, persisted as items.json plus one PNG per image item.
@MainActor
public final class ClipStore: ObservableObject {
    @Published public private(set) var items: [ClipItem] = []
    /// The most recently deleted item, kept until undo or the next delete.
    @Published public private(set) var lastDeleted: ClipItem?

    public let directory: URL
    public var imagesDirectory: URL { directory.appendingPathComponent("images", isDirectory: true) }
    private var indexURL: URL { directory.appendingPathComponent("items.json") }
    private var lastDeletedIndex = 0

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
    }

    public func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder.store.decode([ClipItem].self, from: data)
        else { return }
        items = decoded.sorted { $0.createdAt > $1.createdAt }
    }

    public func imageURL(for item: ClipItem) -> URL? {
        item.imageName.map { imagesDirectory.appendingPathComponent($0) }
    }

    public func faviconURL(for item: ClipItem) -> URL? {
        item.faviconName.map { imagesDirectory.appendingPathComponent($0) }
    }

    public func previewURL(for item: ClipItem) -> URL? {
        item.previewName.map { imagesDirectory.appendingPathComponent($0) }
    }

    public func richTextURL(for item: ClipItem) -> URL? {
        item.richTextName.map { imagesDirectory.appendingPathComponent($0) }
    }

    /// Writes a payload file (PNG or RTF) for a new item and returns its file name.
    public func storeFile(_ data: Data, id: UUID, ext: String) throws -> String {
        let name = "\(id.uuidString).\(ext)"
        try data.write(to: imagesDirectory.appendingPathComponent(name), options: .atomic)
        return name
    }

    /// Adds an item at the top. Copying identical content again moves the existing item up instead.
    /// Returns the id of the item now at the top.
    @discardableResult
    public func add(_ item: ClipItem) -> UUID {
        if let i = items.firstIndex(where: { $0.signature == item.signature }) {
            var existing = items.remove(at: i)
            if item.imageName != existing.imageName || item.richTextName != existing.richTextName { removeImageFile(item) }
            existing.createdAt = item.createdAt
            existing.sourceBundleID = item.sourceBundleID ?? existing.sourceBundleID
            existing.sourceName = item.sourceName ?? existing.sourceName
            existing.picked = item.picked
            items.insert(existing, at: 0)
        } else {
            items.insert(item, at: 0)
        }
        save()
        return items[0].id
    }

    public func item(_ id: UUID) -> ClipItem? { items.first { $0.id == id } }

    /// Changes an item in place, for details that arrive later such as a link's title.
    public func update(_ id: UUID, _ change: (inout ClipItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
        save()
    }

    /// Moves an item to the top, for example after pasting it.
    public func bump(_ id: UUID, now: Date = Date()) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        var item = items.remove(at: i)
        item.createdAt = now
        items.insert(item, at: 0)
        save()
    }

    public func togglePin(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].pinned.toggle()
        save()
    }

    /// Gives an item a name. An empty name goes back to the item's own title.
    public func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        update(id) { $0.customTitle = trimmed.isEmpty ? nil : String(trimmed.prefix(120)) }
    }

    public func toggleFavorite(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].favorite.toggle()
        save()
    }

    /// Removes one item. Its image file stays on disk until the deletion can no longer be undone.
    public func delete(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        if let previous = lastDeleted { removeImageFile(previous) }
        lastDeleted = items.remove(at: i)
        lastDeletedIndex = i
        save()
    }

    public func undoDelete() {
        guard let item = lastDeleted else { return }
        items.insert(item, at: min(lastDeletedIndex, items.count))
        lastDeleted = nil
        save()
    }

    /// Makes the last deletion permanent.
    public func commitDelete() {
        if let item = lastDeleted { removeImageFile(item) }
        lastDeleted = nil
    }

    public func clearAll(keepPinned: Bool = true) {
        commitDelete()
        // Favorites always stay.
        let goes: (ClipItem) -> Bool = { !$0.favorite && (!keepPinned || !$0.pinned) }
        items.filter(goes).forEach(removeImageFile)
        items.removeAll(where: goes)
        save()
    }

    public func prune(days: Int, now: Date = Date()) {
        let expired = History.expired(items, days: days, now: now)
        guard !expired.isEmpty else { return }
        let ids = Set(expired.map(\.id))
        expired.forEach(removeImageFile)
        items.removeAll { ids.contains($0.id) }
        save()
    }

    /// Removes the item's payload files (image and rich text).
    private func removeImageFile(_ item: ClipItem) {
        for url in [imageURL(for: item), richTextURL(for: item), faviconURL(for: item), previewURL(for: item)].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func save() {
        guard let data = try? JSONEncoder.store.encode(items) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}

extension JSONEncoder {
    static var store: JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    static var store: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
