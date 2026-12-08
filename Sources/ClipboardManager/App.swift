import AppKit
import Carbon.HIToolbox
import ClipCore
import Combine
import SwiftUI

@main
enum Main {
    @MainActor static func main() {
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            Snapshot.render(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

enum AppPaths {
    /// Where history is stored. CLIPBOARD_MANAGER_DATA overrides it, for testing.
    static var support: URL {
        if let override = ProcessInfo.processInfo.environment["CLIPBOARD_MANAGER_DATA"] {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Clipboard Manager", isDirectory: true)
    }
}

/// A borderless panel that takes keyboard focus without activating the app,
/// so the app you were using stays in front and receives the paste.
final class ClipPanel: NSPanel {
    init(contentView: NSView) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: Theme.panelWidth, height: Theme.panelHeight),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        self.contentView = contentView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let settings = AppSettings()
    private lazy var store = ClipStore(directory: AppPaths.support)
    private lazy var controller = Controller(store: store, settings: settings)
    private lazy var updates = UpdateChecker(settings: settings)
    private var watcher: PasteboardWatcher!
    private var statusItem: NSStatusItem!
    private var panel: ClipPanel!
    private var hosting: NSView!
    private var hotKey: HotKey?
    private var pickHotKey: HotKey?
    private let colorPicker = ColorPicker()
    private var keyMonitor: Any?
    private var pruneTimer: Timer?
    private var cancellables: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        store.load()
        store.prune(days: settings.retentionDays)

        watcher = PasteboardWatcher(store: store, settings: settings)
        watcher.start()
        watcher.backfillGIFPreviews()
        watcher.backfillImageText()
        watcher.reclassifyColors()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "list.clipboard", accessibilityDescription: "Clipboard history")
            button.target = self
            button.action = #selector(statusItemClicked)
        }

        let root = PanelView()
            .environmentObject(controller)
            .environmentObject(store)
            .environmentObject(settings)
            .environmentObject(updates)
        hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(x: 0, y: 0, width: Theme.panelWidth, height: Theme.panelHeight)
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        let container = NSView(frame: hosting.frame)
        container.wantsLayer = true
        container.addSubview(hosting)
        panel = ClipPanel(contentView: container)
        panel.delegate = self

        controller.hidePanel = { [weak self] in self?.hidePanel() }
        controller.willWritePasteboard = { [weak self] in self?.watcher.ignoreCurrentContents() }
        controller.refreshLinkPreview = { [weak self] id in self?.watcher.fetchPreview(id, again: true) }
        controller.hotKeyChanged = { [weak self] in self?.registerHotKey() }
        controller.pickColor = { [weak self] in self?.pickColor() }
        registerHotKey()
        updates.start()
        pickHotKey = HotKey(combo: KeyCombo(keyCode: UInt32(kVK_ANSI_C), modifiers: NSEvent.ModifierFlags([.control, .command]).rawValue, keyLabel: "C"), id: 2) { [weak self] in
            MainActor.assumeIsolated { self?.pickColor() }
        }

        settings.$retentionDays.dropFirst().sink { [weak self] days in self?.store.prune(days: days) }.store(in: &cancellables)
        settings.$recognizeImageText.dropFirst().sink { [weak self] enabled in
            if enabled { self?.watcher.backfillImageText() }
        }.store(in: &cancellables)
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self.map { $0.store.prune(days: $0.settings.retentionDays) } }
        }

        if CommandLine.arguments.contains("--open") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.showPanel(atMouse: CommandLine.arguments.contains("--at-mouse")) }
        }
    }

    private func registerHotKey() {
        hotKey = nil
        hotKey = HotKey(combo: settings.hotKey) { [weak self] in
            MainActor.assumeIsolated { self?.togglePanel(atMouse: true) }
        }
    }

    /// Picks a colour on screen, copies it and adds it to history as a picked colour.
    private func pickColor() {
        hidePanel()
        colorPicker.pick { [weak self] pick in
            guard let self, let pick else { return }
            let hex = pick.color.hex
            var item = ClipItem(kind: .color, text: hex, byteCount: hex.utf8.count, sourceBundleID: pick.bundleID,
                                sourceName: pick.appName, signature: "txt:" + hex)
            item.picked = true
            self.store.add(item)
            self.controller.copyText(pick.copyText)
            if self.settings.copySound { NSSound(named: "Purr").map { $0.volume = 0.25; $0.play() } }
        }
    }

    @objc private func statusItemClicked() { togglePanel(atMouse: false) }

    private func togglePanel(atMouse: Bool) {
        panel.isVisible ? hidePanel() : showPanel(atMouse: atMouse)
    }

    /// Top-left corner for the panel: under the menu bar icon, or at the mouse pointer for the shortcut.
    private func panelOrigin(atMouse: Bool) -> NSPoint {
        let w = Theme.panelWidth, h = Theme.panelHeight
        if atMouse {
            let mouse = NSEvent.mouseLocation
            let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
            let visible = screen?.visibleFrame ?? .zero
            let x = min(max(mouse.x - 12, visible.minX + 8), visible.maxX - w - 8)
            // Open below the pointer; near the bottom of the screen, move up so it fits.
            let top = min(max(mouse.y + 6, visible.minY + h + 8), visible.maxY - 4)
            return NSPoint(x: x, y: top)
        }
        let button = statusItem.button
        let visible = (button?.window?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
        var anchor = button.flatMap { b in b.window.map { $0.convertToScreen(b.convert(b.bounds, to: nil)) } } ?? .zero
        // Right after launch, or when the icon is hidden behind the notch, the button may not be in the menu bar yet.
        if anchor.width == 0 || anchor.minY < visible.maxY - 4 {
            anchor = NSRect(x: visible.maxX - w / 2 - 8, y: visible.maxY, width: 0, height: 0)
        }
        let x = min(max(anchor.midX - w / 2, visible.minX + 8), visible.maxX - w - 8)
        return NSPoint(x: x, y: anchor.minY - 6)
    }

    private func showPanel(atMouse: Bool = false) {
        panel.setFrameTopLeftPoint(panelOrigin(atMouse: atMouse))
        controller.prepareForOpen()
        Unfold.prepare(hosting, in: panel)
        panel.makeKeyAndOrderFront(nil)
        if !atMouse { statusItem.button?.highlight(true) }
        // Let SwiftUI draw the fresh state first, then unfold a picture of it.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panel.isVisible else { return }
            self.focusSearch()
            Unfold.play(self.hosting, in: self.panel)
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            if self.controller.handleKey(event) { return nil }
            return self.routeUnhandledKey(event)
        }
    }

    /// Keys the panel doesn't use would make macOS play its alert sound. Send editing shortcuts
    /// to the search field (a menu bar app has no Edit menu to do it), give typing to the
    /// search field, and swallow the rest.
    private func routeUnhandledKey(_ event: NSEvent) -> NSEvent? {
        let editing = panel.firstResponder is NSTextView
        if event.modifierFlags.contains(.command) {
            let actions: [String: Selector] = [
                "a": #selector(NSText.selectAll(_:)), "c": #selector(NSText.copy(_:)),
                "v": #selector(NSText.paste(_:)), "x": #selector(NSText.cut(_:)),
                "z": Selector(("undo:")),
            ]
            if editing, let key = event.charactersIgnoringModifiers?.lowercased(), let action = actions[key] {
                NSApp.sendAction(action, to: nil, from: self)
            }
            return nil
        }
        if editing { return event }
        // Typing with nothing focused goes to the search field.
        if let chars = event.characters, !chars.isEmpty, chars.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
            focusSearch()
            if panel.firstResponder is NSTextView { return event }
        }
        return nil
    }

    /// Puts the cursor in the search field. SwiftUI's focus state can say the field is focused
    /// after the panel was hidden while AppKit has moved focus elsewhere, so set it in AppKit.
    private func focusSearch() {
        guard controller.screen == .list, controller.renamingID == nil,
              !(panel.firstResponder is NSTextView),
              let field = Self.firstEditableField(in: hosting) else { return }
        panel.makeFirstResponder(field)
    }

    private static func firstEditableField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        for subview in view.subviews {
            if let field = firstEditableField(in: subview) { return field }
        }
        return nil
    }

    private func hidePanel() {
        guard panel.isVisible else { return }
        Unfold.cancel(hosting, in: panel)
        panel.orderOut(nil)
        statusItem.button?.highlight(false)
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        controller.recordingShortcut = false
    }

    func windowDidResignKey(_ notification: Notification) {
        hidePanel()
    }
}
