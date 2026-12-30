import AppKit

/// Asks GitHub which version is the latest, when you choose Check for Updates
/// and, unless you turn that off, once a day. Sends nothing about you, and
/// installs nothing by itself: the button opens the download page.
///
/// This build follows the releases of its own fork, not of the upstream Caps
/// Pulse: an upstream release would replace it with the original behaviour.
// (plain: compiled without the SwiftUIMacros plugin)
final class Updates: NSObject {
    enum Answer { case newer(String), upToDate, failed }

    /// The releases of this fork. Can be overridden at build time, for a
    /// different fork or a test.
    static let repository = "sonnic93/caps-pulse"
    static let pageAddress = "https://github.com/\(repository)/releases/latest"
    static let changelogAddress = "https://github.com/\(repository)/releases"
    static let sourceAddress = "https://api.github.com/repos/\(repository)/releases/latest"

    private static let page = URL(string: pageAddress)!
    private static let changelog = URL(string: changelogAddress)!
    private static let source = URL(string: sourceAddress)!

    private let saved = UserDefaults.standard
    private let changed: () -> Void
    private let found: (String) -> Void         // the daily check found something new
    private var timer: Timer?
    private var checking = false
    private(set) var latest: Release?       // from the last check since the app opened

    init(changed: @escaping () -> Void, found: @escaping (String) -> Void) {
        self.changed = changed
        self.found = found
        super.init()
    }

    /// The automatic check. On unless you turned it off.
    private(set) var automatic = true

    /// The newer version, if there is one.
    var available: String? {
        guard let latest = saved.string(forKey: "latestVersion"), Self.isNewer(latest) else { return nil }
        return latest
    }

    static func isNewer(_ version: String) -> Bool {
        guard let new = numbers(version), let old = numbers(present) else { return false }
        return old.lexicographicallyPrecedes(new)
    }

    static var present: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    func start() {
        automatic = saved.object(forKey: "checkForUpdates") as? Bool ?? true
        checkIfDue()
        let timer = Timer(timeInterval: 3600, target: self, selector: #selector(checkIfDue),
                          userInfo: nil, repeats: true)
        timer.tolerance = 300
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Turns the automatic check on or off. Turning it on checks right away.
    func setAutomatic(_ on: Bool) {
        automatic = on
        saved.set(on, forKey: "checkForUpdates")
        if on { saved.removeObject(forKey: "lastUpdateCheck") }      // so it checks now
        checkIfDue()
    }

    func openPage() { NSWorkspace.shared.open(Self.page) }
    func openChangelog() { NSWorkspace.shared.open(Self.changelog) }

    @objc private func checkIfDue() {
        guard automatic, !checking else { return }
        let last = saved.object(forKey: "lastUpdateCheck") as? Date ?? .distantPast
        let age = Date().timeIntervalSince(last)
        guard age > 24 * 3600 || age < 0 else { return }
        checking = true
        Task {
            let answer = await check()  // without one, the next try is in an hour
            checking = false
            if case .newer(let version) = answer, saved.string(forKey: "announcedVersion") != version {
                found(version)
            }
        }
    }

    /// Each version gets only one window by itself.
    func markAnnounced(_ version: String) { saved.set(version, forKey: "announcedVersion") }

    func check() async -> Answer {
        guard let release = await Self.load() else { return .failed }
        latest = release
        saved.set(Date(), forKey: "lastUpdateCheck")
        saved.set(release.version, forKey: "latestVersion")
        changed()
        return available.map { .newer($0) } ?? .upToDate
    }

    // MARK: GitHub

    /// The parts used of what GitHub answers.
    private struct Answered: Decodable {
        let tag_name: String
        let body: String?
        let published_at: Date?
    }

    private static func load() async -> Release? {
        await load(from: source)
    }

    /// Reads one releases/latest answer. `url` can be a local file, for a test.
    static func load(from url: URL) async -> Release? {
        let settings = URLSessionConfiguration.ephemeral        // no cookies, nothing stored
        settings.timeoutIntervalForRequest = 10
        let session = URLSession(configuration: settings)
        defer { session.finishTasksAndInvalidate() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let answer = try? decoder.decode(Answered.self, from: data) else { return nil }
        let tag = answer.tag_name
        let version = tag.lowercased().hasPrefix("v") ? String(tag.dropFirst()) : tag
        guard numbers(version) != nil else { return nil }
        let style = Date.FormatStyle(date: .long, time: .omitted, locale: Locale(identifier: "en_US"))
        return Release(version: version, date: answer.published_at?.formatted(style) ?? "",
                       notes: Release.notes(from: answer.body ?? ""))
    }

    /// "1.2.0" as [1, 2], so that 1.10 counts as newer than 1.9, and 1.2.0 as
    /// the same as 1.2.
    private static func numbers(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        var numbers = parts.compactMap { Int($0) }
        guard numbers.count == parts.count, numbers.allSatisfy({ $0 >= 0 }) else { return nil }
        while numbers.last == 0 { numbers.removeLast() }
        return numbers
    }
}
