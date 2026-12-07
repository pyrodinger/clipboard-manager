import AppKit
import Carbon.HIToolbox
import ClipCore
import ServiceManagement

/// A global keyboard shortcut.
struct KeyCombo: Codable, Equatable {
    var keyCode: UInt32
    /// NSEvent.ModifierFlags raw value, device-independent bits only.
    var modifiers: UInt
    var keyLabel: String

    static let `default` = KeyCombo(
        keyCode: UInt32(kVK_ANSI_V),
        modifiers: NSEvent.ModifierFlags([.command, .shift]).rawValue,
        keyLabel: "V"
    )

    var flags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    /// Modifier symbols in macOS order, then the key.
    var symbols: [String] {
        var s: [String] = []
        if flags.contains(.control) { s.append("⌃") }
        if flags.contains(.option) { s.append("⌥") }
        if flags.contains(.shift) { s.append("⇧") }
        if flags.contains(.command) { s.append("⌘") }
        return s + [keyLabel]
    }

    var carbonModifiers: UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= UInt32(cmdKey) }
        if flags.contains(.shift) { m |= UInt32(shiftKey) }
        if flags.contains(.option) { m |= UInt32(optionKey) }
        if flags.contains(.control) { m |= UInt32(controlKey) }
        return m
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let retentionChoices = [1, 3, 7, 14]

    private let defaults = UserDefaults.standard

    @Published var retentionDays: Int { didSet { defaults.set(retentionDays, forKey: "retentionDays") } }
    @Published var keepText: Bool { didSet { defaults.set(keepText, forKey: "keepText") } }
    @Published var keepImages: Bool { didSet { defaults.set(keepImages, forKey: "keepImages") } }
    @Published var keepLinks: Bool { didSet { defaults.set(keepLinks, forKey: "keepLinks") } }
    @Published var keepFiles: Bool { didSet { defaults.set(keepFiles, forKey: "keepFiles") } }
    @Published var keepColors: Bool { didSet { defaults.set(keepColors, forKey: "keepColors") } }
    /// How much a hovered item grows: 1 is off, 3 is the largest.
    @Published var magnification: Double { didSet { defaults.set(magnification, forKey: "magnification") } }
    static let magnificationRange = 1.0...3.0
    @Published var copySound: Bool { didSet { defaults.set(copySound, forKey: "copySound") } }
    @Published var fetchLinkPreviews: Bool { didSet { defaults.set(fetchLinkPreviews, forKey: "fetchLinkPreviews") } }
    @Published var recognizeImageText: Bool { didSet { defaults.set(recognizeImageText, forKey: "recognizeImageText") } }
    @Published var checkForUpdates: Bool { didSet { defaults.set(checkForUpdates, forKey: "checkForUpdates") } }
    @Published var hotKey: KeyCombo {
        didSet { defaults.set(try? JSONEncoder().encode(hotKey), forKey: "hotKey") }
    }

    init() {
        defaults.register(defaults: [
            "retentionDays": 7, "keepText": true, "keepImages": true,
            "keepLinks": true, "keepFiles": true, "keepColors": true, "fetchLinkPreviews": true, "recognizeImageText": true, "copySound": true, "magnification": 2.2, "checkForUpdates": true,
        ])
        retentionDays = defaults.integer(forKey: "retentionDays")
        keepText = defaults.bool(forKey: "keepText")
        keepImages = defaults.bool(forKey: "keepImages")
        keepLinks = defaults.bool(forKey: "keepLinks")
        keepFiles = defaults.bool(forKey: "keepFiles")
        keepColors = defaults.bool(forKey: "keepColors")
        fetchLinkPreviews = defaults.bool(forKey: "fetchLinkPreviews")
        recognizeImageText = defaults.bool(forKey: "recognizeImageText")
        copySound = defaults.bool(forKey: "copySound")
        checkForUpdates = defaults.bool(forKey: "checkForUpdates")
        magnification = defaults.double(forKey: "magnification")
        hotKey = defaults.data(forKey: "hotKey").flatMap { try? JSONDecoder().decode(KeyCombo.self, from: $0) } ?? .default
    }

    func keeps(_ kind: ClipKind) -> Bool {
        switch kind {
        case .text, .code: keepText
        case .image: keepImages
        case .link: keepLinks
        case .file: keepFiles
        case .color: keepColors
        }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                NSLog("Launch at login change failed: \(error)")
            }
        }
    }
}
