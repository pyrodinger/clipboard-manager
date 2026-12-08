import AppKit
import Foundation

/// Fetches a page once to find its title, site icon and preview image.
enum LinkPreview {
    struct Result {
        var title: String?
        var icon: Data?
        /// The page's preview image, kept as a GIF when it is one so it still plays.
        var preview: Data?
        var previewExt = "preview.jpg"
    }

    static func fetch(_ url: URL) async -> Result {
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return Result() }
        let base = response.url ?? url
        // Only the head matters, and pages can be large.
        let html = String(decoding: data.prefix(300_000), as: UTF8.self)
        let title = (meta(html, "og:title") ?? tagText(html, "title")).map(clean)
        var result = Result(title: title)
        if let (data, ext) = await previewImage(html, base: base) { result.preview = data; result.previewExt = ext }
        var iconURLs = linkIcons(html).compactMap { URL(string: $0, relativeTo: base)?.absoluteURL }
        if let host = base.host() { iconURLs.append(URL(string: "https://\(host)/favicon.ico")!) }
        for iconURL in iconURLs {
            if let png = await iconPNG(iconURL) { result.icon = png; break }
        }
        return result
    }

    /// The page's og:image. GIF sites such as Tenor and Giphy name the GIF itself, which is kept as is;
    /// anything else is shrunk to a JPEG so a history full of links stays small.
    private static func previewImage(_ html: String, base: URL) async -> (Data, String)? {
        guard let src = meta(html, "og:image") ?? meta(html, "twitter:image") ?? meta(html, "twitter:image:src"),
              let url = URL(string: clean(src), relativeTo: base)?.absoluteURL,
              let (data, _) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 10)),
              data.count < 15_000_000 else { return nil }
        if data.starts(with: Array("GIF8".utf8)) { return (data, "preview.gif") }
        guard let image = NSImage(data: data), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              cg.width >= 64, cg.height >= 32 else { return nil }
        let scale = min(1, 1000 / Double(cg.width))
        let w = Int(Double(cg.width) * scale), h = Int(Double(cg.height) * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor.white)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let out = ctx.makeImage(),
              let jpeg = NSBitmapImageRep(cgImage: out).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return nil }
        return (jpeg, "preview.jpg")
    }

    private static func iconPNG(_ url: URL) async -> Data? {
        guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 6)),
              (response as? HTTPURLResponse)?.statusCode ?? 200 < 400,
              let image = NSImage(data: data), image.isValid else { return nil }
        let side = 64
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: HTML scraping, enough for <head>.

    private static func tags(_ html: String, _ name: String) -> [String] {
        let pattern = "<\(name)\\b[^>]*>"
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        return re.matches(in: html, range: NSRange(html.startIndex..., in: html)).compactMap { Range($0.range, in: html).map { String(html[$0]) } }
    }

    private static func attribute(_ tag: String, _ name: String) -> String? {
        let pattern = "\\b\(name)\\s*=\\s*(\"([^\"]*)\"|'([^']*)')"
        guard let re = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let m = re.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)) else { return nil }
        for i in [2, 3] { if let r = Range(m.range(at: i), in: tag) { return String(tag[r]) } }
        return nil
    }

    private static func meta(_ html: String, _ property: String) -> String? {
        tags(html, "meta").first { (attribute($0, "property") ?? attribute($0, "name"))?.lowercased() == property }
            .flatMap { attribute($0, "content") }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func tagText(_ html: String, _ name: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: "<\(name)\\b[^>]*>([\\s\\S]*?)</\(name)>", options: .caseInsensitive),
              let m = re.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let r = Range(m.range(at: 1), in: html) else { return nil }
        let text = String(html[r])
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }

    /// Icon links, largest first, skipping SVG which NSImage draws poorly at small sizes.
    private static func linkIcons(_ html: String) -> [String] {
        let icons = tags(html, "link").filter {
            let rel = attribute($0, "rel")?.lowercased() ?? ""
            return rel.contains("icon") && !rel.contains("mask")
        }
        func size(_ tag: String) -> Int { Int(attribute(tag, "sizes")?.split(separator: "x").first ?? "") ?? 16 }
        return icons.sorted { size($0) > size($1) }
            .compactMap { attribute($0, "href") }
            .filter { !$0.lowercased().hasSuffix(".svg") }
    }

    private static func clean(_ s: String) -> String {
        var text = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&#x27;": "'", "&apos;": "'", "&nbsp;": " ", "&mdash;": "—", "&ndash;": "–", "&hellip;": "…", "&rsquo;": "’", "&lsquo;": "‘", "&ldquo;": "“", "&rdquo;": "”"]
        for (k, v) in entities { text = text.replacingOccurrences(of: k, with: v) }
        // Numeric entities like &#8217;
        if let re = try? NSRegularExpression(pattern: "&#(x?)([0-9a-fA-F]+);") {
            for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed() {
                guard let whole = Range(m.range, in: text), let hexR = Range(m.range(at: 1), in: text), let numR = Range(m.range(at: 2), in: text),
                      let code = UInt32(text[numR], radix: text[hexR].isEmpty ? 10 : 16), let scalar = Unicode.Scalar(code) else { continue }
                text.replaceSubrange(whole, with: String(Character(scalar)))
            }
        }
        return String(text.prefix(200))
    }
}
