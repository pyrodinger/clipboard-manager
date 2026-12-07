import AppKit
import ClipCore
import ScreenCaptureKit

/// Picks a colour from anywhere on screen. With Screen Recording allowed it shows the app's own loupe
/// over a still of each display; otherwise it asks once and uses the system sampler for now.
@MainActor
final class ColorPicker {
    struct Pick {
        let color: ColorValue
        /// The text to put on the clipboard: the colour in the format shown when it was picked.
        let copyText: String
        let appName: String?
        let bundleID: String?
    }

    private var overlays: [LoupeWindow] = []
    private var monitors: [Any] = []
    private var previousApp: NSRunningApplication?
    private var completion: ((Pick?) -> Void)?
    private var offset = CGPoint.zero
    private var formatIndex = 0
    private var isPicking: Bool { completion != nil }

    static let formats: [(String, (ColorValue) -> String)] = [
        ("HEX", \.hex), ("RGB", \.rgb), ("HSL", \.hsl), ("OKLCH", \.oklch), ("SwiftUI", \.swiftUI),
    ]

    func pick(_ completion: @escaping (Pick?) -> Void) {
        guard !isPicking else { return }
        guard CGPreflightScreenCaptureAccess() else {
            CGRequestScreenCaptureAccess()
            sampleWithSystemLoupe(completion)
            return
        }
        self.completion = completion
        previousApp = NSWorkspace.shared.frontmostApplication
        Task {
            guard let stills = await Self.captureScreens(), !stills.isEmpty else {
                self.completion = nil
                sampleWithSystemLoupe(completion)
                return
            }
            show(stills)
        }
    }

    // MARK: Capture

    /// A still of every display, in sRGB at full pixel resolution, keyed by the screen it shows.
    private static func captureScreens() async -> [(NSScreen, CGImage)]? {
        guard let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else { return nil }
        var result: [(NSScreen, CGImage)] = []
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  let display = content.displays.first(where: { $0.displayID == number }) else { continue }
            let config = SCStreamConfiguration()
            config.width = Int(screen.frame.width * screen.backingScaleFactor)
            config.height = Int(screen.frame.height * screen.backingScaleFactor)
            config.colorSpaceName = CGColorSpace.sRGB
            config.showsCursor = false
            let filter = SCContentFilter(display: display, excludingWindows: [])
            if let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) {
                result.append((screen, image))
            }
        }
        return result
    }

    private func sampleWithSystemLoupe(_ completion: @escaping (Pick?) -> Void) {
        let app = NSWorkspace.shared.frontmostApplication
        NSColorSampler().show { picked in
            guard let ns = picked?.usingColorSpace(.sRGB) else { return completion(nil) }
            let color = ColorValue(red: ns.redComponent, green: ns.greenComponent, blue: ns.blueComponent)
            completion(Pick(color: color, copyText: color.hex, appName: app?.localizedName, bundleID: app?.bundleIdentifier))
        }
    }

    // MARK: Picking

    private func show(_ stills: [(NSScreen, CGImage)]) {
        offset = .zero
        formatIndex = 0
        overlays = stills.map { LoupeWindow(screen: $0.0, image: $0.1) }
        for w in overlays { w.orderFrontRegardless() }
        NSApp.activate(ignoringOtherApps: true)
        (overlays.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? overlays[0]).makeKey()
        NSCursor.hide()
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] e in
            self?.offset = .zero
            self?.redraw()
            return e
        }!)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            self?.commit()
            return nil
        }!)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            self?.handleKey(e)
            return nil
        }!)
        redraw()
    }

    /// The point being sampled, in global screen coordinates: the pointer plus any arrow-key nudges.
    private var point: CGPoint {
        let m = NSEvent.mouseLocation
        return CGPoint(x: m.x + offset.x, y: m.y + offset.y)
    }

    private func handleKey(_ event: NSEvent) {
        let step = 1 / (NSScreen.main?.backingScaleFactor ?? 2)
        switch event.keyCode {
        case 53: finish(nil) // esc
        case 36, 76: commit() // return
        case 49: formatIndex = (formatIndex + 1) % Self.formats.count // space
        case 123: offset.x -= step
        case 124: offset.x += step
        case 125: offset.y -= step
        case 126: offset.y += step
        default: return
        }
        redraw()
    }

    private func redraw() {
        let p = point
        let format = Self.formats[formatIndex]
        for w in overlays { w.loupe.update(point: p, format: format) }
    }

    private func commit() {
        let p = point
        guard let w = overlays.first(where: { NSMouseInRect(p, $0.frame, false) }), let color = w.loupe.color(at: p) else { return finish(nil) }
        let source = Self.app(at: p)
        let text = Self.formats[formatIndex].1(color)
        w.loupe.showCopied()
        // Hold the "Copied" pill for a moment, then hand back to the app that was in front.
        removeMonitors()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            self?.finish(Pick(color: color, copyText: text, appName: source?.name, bundleID: source?.bundleID))
        }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    private func finish(_ pick: Pick?) {
        removeMonitors()
        NSCursor.unhide()
        overlays.forEach { $0.orderOut(nil) }
        overlays = []
        previousApp?.activate()
        let done = completion
        completion = nil
        done?(pick)
    }

    /// Draws the loupe over an image of a screen, for snapshots.
    static func preview(of image: CGImage, screenSize: CGSize, at point: CGPoint, format: Int = 0) -> NSImage {
        let view = LoupeView(image: image, screenFrame: CGRect(origin: .zero, size: screenSize))
        view.update(point: point, format: formats[format])
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        let out = NSImage(size: screenSize)
        out.addRepresentation(rep)
        return out
    }

    /// The app whose window is under a point, so a pick can say where the colour came from.
    private static func app(at point: CGPoint) -> (name: String, bundleID: String?)? {
        guard let primary = NSScreen.screens.first,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        // Window bounds use top-left origin coordinates.
        let flipped = CGPoint(x: point.x, y: primary.frame.maxY - point.y)
        let me = ProcessInfo.processInfo.processIdentifier
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  let b = info[kCGWindowBounds as String] as? [String: CGFloat],
                  CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0).contains(flipped) else { continue }
            let app = NSRunningApplication(processIdentifier: pid)
            return ((app?.localizedName ?? info[kCGWindowOwnerName as String] as? String) ?? "", app?.bundleIdentifier)
        }
        return nil
    }
}

/// A borderless window covering one display, showing a still of it with the loupe on top.
private final class LoupeWindow: NSWindow {
    let loupe: LoupeView

    init(screen: NSScreen, image: CGImage) {
        loupe = LoupeView(image: image, screenFrame: screen.frame)
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        level = .screenSaver
        isOpaque = true
        hasShadow = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        contentView = loupe
    }

    override var canBecomeKey: Bool { true }
}

/// Draws the still of the display, the magnifier with its pixel grid, the value pill and the hint bar.
final class LoupeView: NSView {
    private let image: CGImage
    private let rep: NSBitmapImageRep
    private let screenFrame: CGRect
    private let scale: CGFloat
    private var point: CGPoint?
    private var format: (String, (ColorValue) -> String) = ColorPicker.formats[0]
    private var copied = false

    private let grid = 11
    private let cell: CGFloat = 12
    private var diameter: CGFloat { CGFloat(grid) * cell }

    init(image: CGImage, screenFrame: CGRect) {
        self.image = image
        self.rep = NSBitmapImageRep(cgImage: image)
        self.screenFrame = screenFrame
        self.scale = CGFloat(image.width) / screenFrame.width
        super.init(frame: CGRect(origin: .zero, size: screenFrame.size))
    }

    required init?(coder: NSCoder) { fatalError() }

    func update(point: CGPoint, format: (String, (ColorValue) -> String)) {
        self.point = NSMouseInRect(point, screenFrame, false) ? point : nil
        self.format = format
        copied = false
        needsDisplay = true
    }

    func showCopied() {
        copied = true
        needsDisplay = true
    }

    /// The pixel under a global point, in image pixel coordinates (top-left origin).
    private func pixel(at p: CGPoint) -> (x: Int, y: Int) {
        let x = Int(((p.x - screenFrame.minX) * scale).rounded(.down))
        let y = Int(((screenFrame.maxY - p.y) * scale).rounded(.down))
        return (min(max(x, 0), image.width - 1), min(max(y, 0), image.height - 1))
    }

    func color(at p: CGPoint) -> ColorValue? {
        let px = pixel(at: p)
        guard let c = rep.colorAt(x: px.x, y: px.y) else { return nil }
        let s = c.usingColorSpace(.sRGB) ?? c
        return ColorValue(red: s.redComponent, green: s.greenComponent, blue: s.blueComponent)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.draw(image, in: bounds)
        drawHints()
        guard let point, let color = color(at: point) else { return }

        let center = CGPoint(x: point.x - screenFrame.minX, y: point.y - screenFrame.minY)
        let loupe = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)

        // Magnified pixels, clipped to a circle.
        let px = pixel(at: point)
        let half = grid / 2
        ctx.saveGState()
        ctx.addEllipse(in: loupe)
        ctx.clip()
        ctx.interpolationQuality = .none
        if let crop = image.cropping(to: CGRect(x: px.x - half, y: px.y - half, width: grid, height: grid)) {
            ctx.draw(crop, in: loupe)
        }
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.12).cgColor)
        ctx.setLineWidth(1)
        for i in 1..<grid {
            let o = CGFloat(i) * cell
            ctx.move(to: CGPoint(x: loupe.minX + o, y: loupe.minY)); ctx.addLine(to: CGPoint(x: loupe.minX + o, y: loupe.maxY))
            ctx.move(to: CGPoint(x: loupe.minX, y: loupe.minY + o)); ctx.addLine(to: CGPoint(x: loupe.maxX, y: loupe.minY + o))
        }
        ctx.strokePath()
        ctx.restoreGState()

        // The centre pixel: a dark outline inside a white one, readable on any colour.
        let mid = CGRect(x: loupe.minX + CGFloat(half) * cell, y: loupe.minY + CGFloat(half) * cell, width: cell, height: cell)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.6).cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(mid.insetBy(dx: -1.5, dy: -1.5))
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(mid.insetBy(dx: -0.25, dy: -0.25))

        // Ring.
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 14, color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(4)
        ctx.strokeEllipse(in: loupe.insetBy(dx: -2, dy: -2))
        ctx.setShadow(offset: .zero, blur: 0)
        ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.18).cgColor)
        ctx.setLineWidth(1)
        ctx.strokeEllipse(in: loupe.insetBy(dx: -4.5, dy: -4.5))

        drawPill(color: color, below: loupe)
    }

    private func drawPill(color: ColorValue, below loupe: CGRect) {
        let value = copied ? "Copied" : format.1(color)
        let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .medium)
        let text = NSAttributedString(string: value, attributes: [.font: font, .foregroundColor: NSColor.white])
        let size = text.size()
        let dot: CGFloat = 12
        let width = min(size.width + dot + 8 + 24, 300)
        var pill = CGRect(x: loupe.midX - width / 2, y: loupe.minY - 14 - 28, width: width, height: 28)
        if pill.minY < 8 { pill.origin.y = loupe.maxY + 14 }
        let path = NSBezierPath(roundedRect: pill, xRadius: 14, yRadius: 14)
        NSColor(white: 0.08, alpha: 0.88).setFill()
        path.fill()
        NSColor.white.withAlphaComponent(0.14).setStroke()
        path.stroke()
        let swatch = NSBezierPath(ovalIn: CGRect(x: pill.minX + 10, y: pill.midY - dot / 2, width: dot, height: dot))
        NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: 1).setFill()
        swatch.fill()
        NSColor.white.withAlphaComponent(0.5).setStroke()
        swatch.stroke()
        let textRect = CGRect(x: pill.minX + 10 + dot + 8, y: pill.midY - size.height / 2, width: pill.width - dot - 32, height: size.height)
        let clipped = NSMutableAttributedString(attributedString: text)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        clipped.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: clipped.length))
        clipped.draw(with: textRect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
    }

    private func drawHints() {
        let hints = [("Click", "Copy"), ("Space", "Format"), ("← ↑ → ↓", "Nudge"), ("esc", "Cancel")]
        let keyFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let labelFont = NSFont.systemFont(ofSize: 12)
        let parts = hints.map { k, l in
            (NSAttributedString(string: k, attributes: [.font: keyFont, .foregroundColor: NSColor.white]),
             NSAttributedString(string: l, attributes: [.font: labelFont, .foregroundColor: NSColor.white.withAlphaComponent(0.7)]))
        }
        let gap: CGFloat = 18, inner: CGFloat = 6, keyPad: CGFloat = 6
        let width = parts.reduce(0) { $0 + $1.0.size().width + keyPad * 2 + inner + $1.1.size().width } + gap * CGFloat(parts.count - 1) + 28
        let bar = CGRect(x: bounds.midX - width / 2, y: 40, width: width, height: 36)
        NSColor(white: 0.08, alpha: 0.85).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 18, yRadius: 18).fill()
        var x = bar.minX + 14
        for (key, label) in parts {
            let ks = key.size()
            let keyRect = CGRect(x: x, y: bar.midY - 10, width: ks.width + keyPad * 2, height: 20)
            NSColor.white.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: keyRect, xRadius: 5, yRadius: 5).fill()
            key.draw(at: CGPoint(x: x + keyPad, y: bar.midY - ks.height / 2))
            x = keyRect.maxX + inner
            let ls = label.size()
            label.draw(at: CGPoint(x: x, y: bar.midY - ls.height / 2))
            x += ls.width + gap
        }
    }
}
