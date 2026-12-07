import Foundation
import ClipCore

struct ClassifierTests {
    func hexColors() {
        expect(Classifier.kind(forText: "#3D8BFF", sourceBundleID: nil) == .color)
        expect(Classifier.kind(forText: "  #fff \n", sourceBundleID: nil) == .color)
        expect(Classifier.kind(forText: "3D8BFF", sourceBundleID: nil) == .color)
        expect(Classifier.kind(forText: "E5E5E5", sourceBundleID: "com.figma.DesktopBeta") == .color)
        expect(Classifier.kind(forText: "E5E5E580", sourceBundleID: "com.figma.Desktop") == .color)
        expect(Classifier.kind(forText: "facade", sourceBundleID: nil) == .text)
        expect(Classifier.kind(forText: "123456", sourceBundleID: nil) == .text)
        expect(Classifier.kind(forText: "1a2b3c4d", sourceBundleID: nil) == .text)
        expect(Classifier.kind(forText: "#12345", sourceBundleID: nil) == .text)
    }

    func links() {
        expect(Classifier.kind(forText: "https://www.inspora.design/posts/x", sourceBundleID: nil) == .link)
        expect(Classifier.kind(forText: "see https://a.com now", sourceBundleID: nil) == .text)
        expect(Classifier.kind(forText: "ftp://a.com", sourceBundleID: nil) == .text)
    }

    func code() {
        expect(Classifier.kind(forText: "git push -u origin main", sourceBundleID: "com.apple.Terminal") == .code)
        expect(Classifier.kind(forText: "func a() {\n  return 1;\n}", sourceBundleID: nil) == .code)
        expect(Classifier.kind(forText: "Meeting moved to 3:30, same room", sourceBundleID: "com.apple.MobileSMS") == .text)
    }

    func passwordManagersAreSkipped() {
        expect(Classifier.shouldSkip(types: ["public.utf8-plain-text", "org.nspasteboard.ConcealedType"]))
        expect(!Classifier.shouldSkip(types: ["public.utf8-plain-text"]))
    }
}

struct ColorTests {
    func formats() {
        let c = ColorValue(hex: "3d8bff")!
        expect(c.hex == "#3D8BFF")
        expect(c.rgb == "61, 139, 255")
        expect(c.hsl == "216°, 100%, 62%")
        expect(c.swiftUI == "Color(red: 0.24, green: 0.55, blue: 1)")
        expect(ColorValue(hex: "#fff")!.hex == "#FFFFFF")
        expect(ColorValue(hex: "#00000080")!.hex == "#00000080")
        expect(ColorValue(hex: "nope") == nil)
        expect(ColorValue.white.oklch == "1.00 0.00 0")
        expect(ColorValue(hex: "#FF0000")!.oklch == "0.63 0.26 29")
    }

    func contrastAndName() {
        let c = ColorValue(hex: "#3D8BFF")!
        expect(String(format: "%.1f", c.contrast(with: .white)) == "3.3")
        expect(String(format: "%.1f", c.contrast(with: .black)) == "6.3")
        expect(ColorValue.grade(3.3) == "AA Large" && ColorValue.grade(6.3) == "AA" && ColorValue.grade(21) == "AAA" && ColorValue.grade(2) == "Fails")
        expect(c.name == "Azure")
        expect(ColorValue(hex: "#FE0101")!.name == "Red")
    }

    func colorsFilter() {
        let color = ClipItem(kind: .color, text: "#3D8BFF", signature: "c")
        expect(ClipFilter.colors.matches(color) && !ClipFilter.text.matches(color))
    }
}

struct HistoryTests {
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    // Saturday 5 Dec 2026, 22:00 UTC
    let now = Date(timeIntervalSince1970: 1_796_508_000)

    func item(_ text: String, hoursAgo: Double, pinned: Bool = false, kind: ClipKind = .text) -> ClipItem {
        ClipItem(kind: kind, text: text, createdAt: now.addingTimeInterval(-hoursAgo * 3600), pinned: pinned, signature: text)
    }

    func groupsPinnedThenByDay() {
        let items = [item("a", hoursAgo: 1), item("b", hoursAgo: 30), item("p", hoursAgo: 100, pinned: true), item("c", hoursAgo: 60)]
        let sections = History.sections(items, now: now, calendar: cal)
        expect(sections.map(\.title) == ["Pinned", "Today", "Yesterday", "Thursday"])
        expect(sections[0].items.map(\.text) == ["p"])
    }

    func filterAndSearch() {
        let items = [item("Invoice due", hoursAgo: 1), item("#3D8BFF", hoursAgo: 2, kind: .color), item("https://a.com", hoursAgo: 3, kind: .link)]
        expect(History.filtered(items, filter: .all, query: "invoice").count == 1)
        expect(History.filtered(items, filter: .text, query: "").count == 1)
        expect(History.filtered(items, filter: .colors, query: "").count == 1)
        expect(History.filtered(items, filter: .links, query: "").count == 1)
    }

    func imageOCRTextIsSearchable() {
        let image = ClipItem(kind: .image, recognizedText: "Quarterly revenue: 42%", signature: "image")
        expect(History.filtered([image], filter: .all, query: "quarterly revenue").count == 1)
    }

    func dailyCountsEndWithToday() {
        let items = [item("a", hoursAgo: 1), item("b", hoursAgo: 2), item("c", hoursAgo: 26), item("old", hoursAgo: 24 * 9)]
        expect(History.dailyCounts(items, days: 7, now: now, calendar: cal) == [0, 0, 0, 0, 0, 1, 2])
    }

    func expiredSkipsPinned() {
        let items = [item("new", hoursAgo: 1), item("old", hoursAgo: 24 * 8), item("oldPinned", hoursAgo: 24 * 8, pinned: true)]
        expect(History.expired(items, days: 7, now: now).map(\.text) == ["old"])
    }

    func timeLabels() {
        expect(History.timeLabel(now.addingTimeInterval(-20), now: now, calendar: cal) == "now")
        expect(History.timeLabel(now.addingTimeInterval(-600), now: now, calendar: cal) == "10 min")
        expect(History.timeLabel(now.addingTimeInterval(-3 * 3600), now: now, calendar: cal) == "3 h")
    }
}

@MainActor struct StoreTests {
    func makeStore() -> ClipStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        return ClipStore(directory: dir)
    }

    func duplicatesMoveToTop() {
        let s = makeStore()
        s.add(ClipItem(kind: .text, text: "a", signature: "a"))
        s.add(ClipItem(kind: .text, text: "b", signature: "b"))
        s.add(ClipItem(kind: .text, text: "a", signature: "a"))
        expect(s.items.map(\.text) == ["a", "b"])
    }

    func deleteAndUndoRestorePosition() {
        let s = makeStore()
        for t in ["c", "b", "a"] { s.add(ClipItem(kind: .text, text: t, signature: t)) }
        let b = s.items[1].id
        s.delete(b)
        expect(s.items.map(\.text) == ["a", "c"])
        s.undoDelete()
        expect(s.items.map(\.text) == ["a", "b", "c"])
    }

    func persistsAcrossLoads() {
        let s = makeStore()
        s.add(ClipItem(kind: .link, text: "https://a.com", signature: "x"))
        s.togglePin(s.items[0].id)
        let reloaded = ClipStore(directory: s.directory)
        reloaded.load()
        expect(reloaded.items.count == 1)
        expect(reloaded.items[0].pinned)
    }

    func linkTitleIsUsedAndSearchable() {
        let s = makeStore()
        let id = s.add(ClipItem(kind: .link, text: "https://inspora.design", signature: "l"))
        s.update(id) { $0.linkTitle = "Inspora — Design inspiration" }
        expect(s.items[0].title == "Inspora — Design inspiration")
        expect(History.filtered(s.items, filter: .all, query: "inspiration").count == 1)
    }

    func favoritesNeverExpireOrClear() {
        let s = makeStore()
        let old = Date().addingTimeInterval(-86_400 * 30)
        s.add(ClipItem(kind: .text, text: "fav", createdAt: old, favorite: true, signature: "fav"))
        s.add(ClipItem(kind: .text, text: "old", createdAt: old, signature: "old"))
        s.prune(days: 7)
        expect(s.items.map(\.text) == ["fav"])
        s.clearAll()
        expect(s.items.map(\.text) == ["fav"])
        // History saved before favorites existed still loads.
        let legacy = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"text","text":"x","createdAt":"2026-12-01T10:00:00Z","pinned":false,"signature":"x"}"#
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        expect((try? decoder.decode(ClipItem.self, from: Data(legacy.utf8)))?.favorite == false)
    }

    func renameChangesTitleAndSearch() {
        let s = makeStore()
        let id = s.add(ClipItem(kind: .text, text: "8f2a-99c1-secret-looking-id", signature: "r"))
        s.rename(id, to: "  Wifi password  ")
        expect(s.items[0].title == "Wifi password")
        expect(History.filtered(s.items, filter: .all, query: "wifi").count == 1)
        expect(History.filtered(s.items, filter: .all, query: "99c1").count == 1)
        s.rename(id, to: " ")
        expect(s.items[0].title == "8f2a-99c1-secret-looking-id" && !s.items[0].isRenamed)
    }

    func gifDetection() {
        expect(ClipItem(kind: .image, imageName: "x.gif", signature: "g").isGIF)
        expect(!ClipItem(kind: .image, imageName: "x.png", signature: "p").isGIF)
        expect(ClipItem(kind: .link, text: "https://tenor.com/view/x", previewName: "x.preview.gif", signature: "t").showsGIF)
    }

    func clearAllKeepsPinned() {
        let s = makeStore()
        s.add(ClipItem(kind: .text, text: "a", signature: "a"))
        s.add(ClipItem(kind: .text, text: "b", signature: "b"))
        s.togglePin(s.items[0].id)
        s.clearAll()
        expect(s.items.map(\.text) == ["b"])
    }

    func pruneRemovesImageFiles() throws {
        let s = makeStore()
        let id = UUID()
        let name = try s.storeFile(Data([1, 2, 3]), id: id, ext: "png")
        s.add(ClipItem(id: id, kind: .image, imageName: name, createdAt: Date().addingTimeInterval(-9 * 86_400), signature: "img"))
        s.prune(days: 7)
        expect(s.items.isEmpty)
        expect(!FileManager.default.fileExists(atPath: s.imagesDirectory.appendingPathComponent(name).path))
    }
}

// MARK: - Runner (Swift Testing macros are unavailable with only the Command Line Tools)

nonisolated(unsafe) var failures = 0
nonisolated(unsafe) var checks = 0

func expect(_ condition: @autoclosure () -> Bool, file: StaticString = #fileID, line: UInt = #line) {
    checks += 1
    if !condition() {
        failures += 1
        print("✗ \(file):\(line)")
    }
}

@MainActor func run(_ name: String, _ body: () throws -> Void) {
    let before = failures
    do { try body() } catch { failures += 1; print("✗ \(name) threw \(error)") }
    print(failures == before ? "✓ \(name)" : "✗ \(name)")
}

@MainActor func main() {
    let c = ClassifierTests()
    run("hexColors", c.hexColors)
    run("links", c.links)
    run("code", c.code)
    run("passwordManagersAreSkipped", c.passwordManagersAreSkipped)
    let h = HistoryTests()
    let col = ColorTests()
    run("colorFormats", col.formats)
    run("colorContrastAndName", col.contrastAndName)
    run("colorsFilter", col.colorsFilter)
    run("groupsPinnedThenByDay", h.groupsPinnedThenByDay)
    run("filterAndSearch", h.filterAndSearch)
    run("imageOCRTextIsSearchable", h.imageOCRTextIsSearchable)
    run("dailyCountsEndWithToday", h.dailyCountsEndWithToday)
    run("expiredSkipsPinned", h.expiredSkipsPinned)
    run("timeLabels", h.timeLabels)
    let s = StoreTests()
    run("duplicatesMoveToTop", s.duplicatesMoveToTop)
    run("deleteAndUndoRestorePosition", s.deleteAndUndoRestorePosition)
    run("persistsAcrossLoads", s.persistsAcrossLoads)
    run("clearAllKeepsPinned", s.clearAllKeepsPinned)
    run("linkTitleIsUsedAndSearchable", s.linkTitleIsUsedAndSearchable)
    run("gifDetection", s.gifDetection)
    run("renameChangesTitleAndSearch", s.renameChangesTitleAndSearch)
    run("favoritesNeverExpireOrClear", s.favoritesNeverExpireOrClear)
    run("pruneRemovesImageFiles", s.pruneRemovesImageFiles)
    print("\(checks) checks, \(failures) failed")
    exit(failures == 0 ? 0 : 1)
}

MainActor.assumeIsolated { main() }
