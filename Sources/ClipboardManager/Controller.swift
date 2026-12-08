import AppKit
import ClipCore
import SwiftUI

/// UI state for the dropdown and the actions behind every key and click.
@MainActor
final class Controller: ObservableObject {
    enum Screen { case list, settings, detail }
    enum Tab { case history, favorites }

    let store: ClipStore
    let settings: AppSettings
    /// Set by the app: hides the panel.
    var hidePanel: () -> Void = {}
    /// Set by the app: called before writing to the pasteboard so the watcher skips our own copy.
    var willWritePasteboard: () -> Void = {}
    /// Set by the app: hides the panel and starts the screen colour picker.
    var pickColor: () -> Void = {}
    /// Set by the app: re-registers the global shortcut.
    var hotKeyChanged: () -> Void = {}
    /// True when rendering static snapshots, where AppKit-backed views are unavailable.
    var isSnapshot = false

    @Published var query = "" { didSet { selectFirst() } }
    @Published var filter: ClipFilter = .all { didSet { selectFirst() } }
    @Published var tab: Tab = .history { didSet { selectFirst() } }
    /// The item whose title is being edited, and the text typed so far.
    @Published var renamingID: UUID?
    /// The item shown on the detail screen.
    @Published var openedID: UUID?
    var openedItem: ClipItem? { openedID.flatMap { store.item($0) } }
    @Published var renameText = ""
    @Published var selectedID: UUID?
    @Published var hoveredID: UUID?
    /// Set when the keyboard moves the selection, so the list scrolls to it. Hovering doesn't scroll.
    @Published var scrollTarget: UUID?
    @Published var screen: Screen = .list
    @Published var toastTitle: String?
    @Published var recordingShortcut = false
    @Published var needsAccessibility = false
    /// Bumped on every open so the search field can take focus again.
    @Published var openCount = 0

    private var toastTask: Task<Void, Never>?

    init(store: ClipStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
    }

    // MARK: Derived

    var sections: [DaySection] {
        let matching = History.filtered(store.items, filter: filter, query: query)
        switch tab {
        case .history: return History.sections(matching)
        case .favorites:
            let favorites = matching.filter(\.favorite)
            return favorites.isEmpty ? [] : [DaySection(id: "favorites", title: "Favorites", items: favorites)]
        }
    }
    var visibleItems: [ClipItem] { sections.flatMap(\.items) }
    var selectedItem: ClipItem? { visibleItems.first { $0.id == selectedID } }

    func shortcutIndex(of item: ClipItem) -> Int? {
        guard let i = visibleItems.firstIndex(where: { $0.id == item.id }), i < 9 else { return nil }
        return i
    }

    // MARK: Lifecycle

    func prepareForOpen() {
        query = ""
        filter = .all
        tab = .history
        renamingID = nil
        screen = .list
        hoveredID = nil
        recordingShortcut = false
        needsAccessibility = !Paster.canPaste && needsAccessibility
        selectFirst()
        openCount += 1
    }

    private func selectFirst() { selectedID = visibleItems.first?.id }

    // MARK: Actions

    func move(_ delta: Int) {
        let items = visibleItems
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.id == selectedID } ?? -1
        selectedID = items[max(0, min(items.count - 1, current + delta))].id
        hoveredID = nil
        scrollTarget = selectedID
    }

    func paste(_ item: ClipItem, plainText: Bool = false) {
        willWritePasteboard()
        Paster.write(item, plainText: plainText, store: store)
        willWritePasteboard()
        store.bump(item.id)
        hidePanel()
        if Paster.canPaste {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { Paster.pressPaste() }
        } else {
            // The item is on the clipboard; the user presses ⌘V. Offer to enable auto-paste next time.
            needsAccessibility = true
        }
    }

    /// Puts text on the clipboard without adding it to history, for copying one format of a colour.
    func copyText(_ text: String) {
        willWritePasteboard()
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        willWritePasteboard()
    }

    func delete(_ item: ClipItem) {
        let items = visibleItems
        if selectedID == item.id, let i = items.firstIndex(where: { $0.id == item.id }) {
            selectedID = i + 1 < items.count ? items[i + 1].id : (i > 0 ? items[i - 1].id : nil)
        }
        store.delete(item.id)
        toastTitle = item.kind == .image ? displayTitle(item) : item.title
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.store.commitDelete()
            self?.toastTitle = nil
        }
    }

    func undoDelete() {
        guard let item = store.lastDeleted else { return }
        toastTask?.cancel()
        store.undoDelete()
        toastTitle = nil
        selectedID = item.id
    }

    func togglePin(_ item: ClipItem) { store.togglePin(item.id) }
    func toggleFavorite(_ item: ClipItem) { store.toggleFavorite(item.id) }

    func startRename(_ item: ClipItem) {
        selectedID = item.id
        renameText = item.isRenamed ? item.title : ""
        renamingID = item.id
    }

    func commitRename() {
        guard let id = renamingID else { return }
        store.rename(id, to: renameText)
        renamingID = nil
    }

    func cancelRename() { renamingID = nil }

    /// Set by the app: fetches a link's preview image again.
    var refreshLinkPreview: (UUID) -> Void = { _ in }
    /// Links already asked for a preview this run, so pages without one are not fetched on every open.
    private var previewRequested: Set<UUID> = []

    func openDetail(_ item: ClipItem) {
        if item.kind == .link, item.previewName == nil, previewRequested.insert(item.id).inserted { refreshLinkPreview(item.id) }
        selectedID = item.id
        hoveredID = nil
        openedID = item.id
        screen = .detail
    }

    func closeDetail() {
        screen = .list
        openedID = nil
    }

    func clearHistory() {
        toastTask?.cancel()
        toastTitle = nil
        store.clearAll(keepPinned: true)
        screen = .list
        selectFirst()
    }

    func setHotKey(_ combo: KeyCombo) {
        settings.hotKey = combo
        recordingShortcut = false
        hotKeyChanged()
    }

    // MARK: Keyboard

    /// Handles a key press while the panel is open. Returns true when the key was used.
    func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let cmd = flags.contains(.command)
        let option = flags.contains(.option)

        if recordingShortcut { return recordShortcut(event, flags: flags) }
        // While renaming, keys go to the name field; ⏎ saves and esc cancels.
        if renamingID != nil {
            switch event.keyCode {
            case 53: cancelRename(); return true
            case 36, 76: commitRename(); return true
            default: return false
            }
        }

        if event.keyCode == 53 { // esc
            if screen == .detail { closeDetail() } else if screen == .settings { screen = .list } else if !query.isEmpty { query = "" } else { hidePanel() }
            return true
        }
        if cmd && event.keyCode == 43 { screen = screen == .list ? .settings : .list; return true } // ⌘,
        if screen == .detail, let item = openedItem {
            switch event.keyCode {
            case 36, 76: paste(item, plainText: option); return true
            case 49: closeDetail(); return true // space
            default: return false
            }
        }
        guard screen == .list else { return false }

        switch event.keyCode {
        case 125: move(1); return true // ↓
        case 126: move(-1); return true // ↑
        case 36, 76: // return
            if let item = selectedItem { paste(item, plainText: option) }
            return true
        case 51 where cmd || query.isEmpty: // ⌫
            if let item = selectedItem { delete(item) }
            return true
        case 35 where cmd: // ⌘P
            if let item = selectedItem { togglePin(item) }
            return true
        case 49 where query.isEmpty, 16 where cmd: // space with an empty search, or ⌘Y, like Quick Look
            if let item = selectedItem { openDetail(item) }
            return true
        case 15 where cmd: // ⌘R
            if let item = selectedItem { startRename(item) }
            return true
        case 2 where cmd: // ⌘D
            if let item = selectedItem { toggleFavorite(item) }
            return true
        case 48: // tab switches between History and Favorites
            tab = tab == .history ? .favorites : .history
            return true
        case 6 where cmd && store.lastDeleted != nil: // ⌘Z
            undoDelete()
            return true
        default:
            let digits: [UInt16: Int] = [18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8]
            if cmd, let n = digits[event.keyCode] {
                let items = visibleItems
                if n < items.count { paste(items[n], plainText: option) }
                return true
            }
            return false
        }
    }

    private func recordShortcut(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        if event.keyCode == 53 { recordingShortcut = false; return true }
        let mods = flags.intersection([.command, .option, .control, .shift])
        guard !mods.intersection([.command, .option, .control]).isEmpty else { return true }
        let label = event.keyCode == 49 ? "Space" : (event.charactersIgnoringModifiers ?? "?").uppercased()
        setHotKey(KeyCombo(keyCode: UInt32(event.keyCode), modifiers: mods.rawValue, keyLabel: label))
        return true
    }

    // MARK: Text

    func displayTitle(_ item: ClipItem) -> String {
        guard item.kind == .image, !item.isRenamed else { return item.title }
        let time = item.createdAt.formatted(date: .omitted, time: .shortened)
        if item.isGIF { return "GIF " + time }
        return (item.sourceBundleID == "com.apple.screencaptureui" ? "Screenshot " : "Image ") + time
    }

    func meta(_ item: ClipItem) -> String {
        var parts: [String] = []
        switch item.kind {
        case .link:
            if let host = URL(string: item.text ?? "")?.host() { parts.append(host.replacingOccurrences(of: "www.", with: "")) }
        case .image:
            if let w = item.pixelWidth, let h = item.pixelHeight { parts.append("\(w)×\(h)") }
        case .file:
            if let b = item.byteCount { parts.append(ByteCountFormatter.string(fromByteCount: Int64(b), countStyle: .file)) }
        default: break
        }
        if item.picked { parts.append("Picked") }
        if let source = item.sourceName { parts.append(source) }
        parts.append(item.pinned ? "pinned" : History.timeLabel(item.createdAt))
        return parts.joined(separator: " · ")
    }
}
