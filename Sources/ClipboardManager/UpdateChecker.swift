import AppKit
import Combine

/// Looks at the app's latest GitHub release once a day and says when it is newer than this build.
/// The request carries nothing about the user; GitHub sees only that someone asked.
@MainActor
final class UpdateChecker: ObservableObject {
    struct Release: Equatable {
        let version: String
        let url: URL
    }

    /// A newer release the user hasn't dismissed.
    @Published private(set) var available: Release?

    private let settings: AppSettings
    private let defaults = UserDefaults.standard
    private var timer: Timer?
    private var cancellable: AnyCancellable?
    private static let latestRelease = URL(string: "https://api.github.com/repos/pyrodinger/clipboard-manager/releases/latest")!

    init(settings: AppSettings, available: Release? = nil) {
        self.settings = settings
        self.available = available
    }

    /// Checks now if a day has passed since the last check, then keeps checking every few hours.
    func start() {
        checkIfDue()
        timer = Timer.scheduledTimer(withTimeInterval: 3 * 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkIfDue() }
        }
        cancellable = settings.$checkForUpdates.dropFirst().sink { [weak self] on in
            if on { self?.check() } else { self?.available = nil }
        }
    }

    func dismiss() {
        if let available { defaults.set(available.version, forKey: "dismissedUpdate") }
        available = nil
    }

    private func checkIfDue() {
        let last = defaults.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        if Date().timeIntervalSince(last) >= 24 * 3600 { check() }
    }

    private func check() {
        guard settings.checkForUpdates, let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else { return }
        var request = URLRequest(url: Self.latestRelease, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        Task {
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String,
                  let page = (json["html_url"] as? String).flatMap(URL.init(string:)) else { return }
            defaults.set(Date(), forKey: "lastUpdateCheck")
            let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
            let isNew = Self.isNewer(version, than: current) && defaults.string(forKey: "dismissedUpdate") != version
            available = isNew && settings.checkForUpdates ? Release(version: version, url: page) : nil
        }
    }

    /// Compares dotted version numbers: 0.10.0 is newer than 0.9.2.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }
}
