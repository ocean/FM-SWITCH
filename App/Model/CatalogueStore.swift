import Foundation
import Observation
import os

/// The firmware list, loaded from the on-device copy at launch and refreshed on request.
///
/// A refresh downloads the list fm-1.drewr.dev builds each day from The Firmware Hub,
/// fm1-editor.com, aroum's FM1 Resource Hub and mutant.cloud. If that can't be read, the app
/// builds the list itself from the same sources.
@MainActor
@Observable
final class CatalogueStore {
    private(set) var catalogue: MergedCatalogue? {
        didSet {
            let entries = catalogue?.entries ?? []
            badges = Dictionary(entries.map { ($0.id, $0.badge) }, uniquingKeysWith: { first, _ in first })
        }
    }
    /// Each firmware's badge, by catalogue ID.
    private(set) var badges: [String: FirmwareBadgeDesign] = [:]
    private(set) var isRefreshing = false
    private(set) var errorMessage: String?
    /// What each firmware's own source said when its page was last opened, by catalogue ID.
    private(set) var sourceChecks: [String: SourceCheck] = [:]
    /// The build picked for each firmware whose releases come in several, by catalogue ID.
    private(set) var chosenBuilds: [String: String] {
        didSet { UserDefaults.standard.set(chosenBuilds, forKey: "chosenBuilds") }
    }
    /// Whether the test release (true) or the stable one (false) was picked, for each firmware
    /// that has both, by catalogue ID.
    private(set) var chosenTracks: [String: Bool] {
        didSet { UserDefaults.standard.set(chosenTracks, forKey: "chosenTracks") }
    }

    /// The pictures in each firmware's README, by catalogue ID, once they've been looked for.
    private(set) var screenshots: [String: [Screenshot]] = [:]
    private var lookingForScreenshots: Set<String> = []

    private let cacheURL: URL

    init(directory: URL = AppDirectories.support) {
        cacheURL = directory.appending(path: "catalogue.json")
        chosenBuilds = UserDefaults.standard.dictionary(forKey: "chosenBuilds") as? [String: String] ?? [:]
        chosenTracks = UserDefaults.standard.dictionary(forKey: "chosenTracks") as? [String: Bool] ?? [:]
        // The first builds cached the hub's feed alone.
        try? FileManager.default.removeItem(at: directory.appending(path: "catalog.json"))
        loadCached()
    }

    /// M-VAVE's firmware first, then by name.
    ///
    /// A newer release found at the firmware's source stands in for the listed one, pointing at the
    /// build picked for it.
    var entries: [CatalogueEntry] {
        (catalogue?.entries ?? []).map(newestKnown).sorted { lhs, rhs in
            if lhs.isOfficial != rhs.isOfficial { return lhs.isOfficial }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    /// The firmware's badge, or one from its name alone if it isn't listed.
    func badge(id: String?, name: String) -> FirmwareBadgeDesign {
        id.flatMap { badges[$0] } ?? FirmwareBadgeDesign(name: name)
    }

    func entry(id: String) -> CatalogueEntry? {
        listedEntry(id: id).map(newestKnown)
    }

    /// The entry as the firmware lists have it, before any newer release found at its source.
    func listedEntry(id: String) -> CatalogueEntry? {
        catalogue?.entries.first { $0.id == id }
    }

    private func newestKnown(_ entry: CatalogueEntry) -> CatalogueEntry {
        var known = defaultBuild(of: entry)
        if let wantsTest = chosenTracks[entry.id], known.otherRelease?.beta == wantsTest {
            known = known.choosingOtherRelease()
        }
        return chosenBuilds[entry.id].map { known.choosing(build: $0) } ?? known
    }

    /// The newest known release, pointing at the build the lists use (if known), before any pick.
    func defaultBuild(of entry: CatalogueEntry) -> CatalogueEntry {
        switch sourceChecks[entry.id]?.outcome {
        case .newer(let newer), .current(let newer): newer
        case .failed, nil: entry
        }
    }

    /// Picks the test release or the stable one, for a firmware that has both; later releases keep
    /// to it.
    func choose(test: Bool, for id: String) {
        chosenTracks[id] = test
    }

    /// Picks one of a release's builds; later releases keep to it.
    func choose(build name: String, for id: String) {
        chosenBuilds[id] = name
    }

    /// Looks for the pictures of a firmware, once a session.
    func findScreenshots(of id: String) async {
        guard screenshots[id] == nil, !lookingForScreenshots.contains(id), let entry = entry(id: id) else { return }
        lookingForScreenshots.insert(id)
        defer { lookingForScreenshots.remove(id) }
        screenshots[id] = await Screenshots.find(for: entry, fetch: Network.fetch)
    }

    /// Asks the firmware's own source (its GitHub releases, or its publisher's site) for a newer
    /// release than the lists show, since they're only rebuilt every so often.
    ///
    /// A result is reused for a few minutes, to stay well inside GitHub's limit on unsigned
    /// requests.
    func checkSource(of id: String) async {
        guard let listed = listedEntry(id: id), ReleaseCheck.source(for: listed) != nil else { return }
        if let previous = sourceChecks[id] {
            let isFresh = Date.now.timeIntervalSince(previous.checkedAt) < 10 * 60
            if previous.outcome == nil || (isFresh && previous.outcome != .failed) { return }
        }
        sourceChecks[id] = SourceCheck(checkedAt: .now, outcome: nil)
        let outcome: SourceCheck.Outcome
        do {
            switch try await ReleaseCheck(fetch: Network.fetch).check(listed) {
            case .newer(let newer): outcome = .newer(newer)
            case .upToDate(let current): outcome = .current(current)
            case .noSource: outcome = .current(listed)
            }
        } catch {
            outcome = .failed
        }
        // The list may have been refreshed meanwhile; only keep a result for the same listing.
        guard listedEntry(id: id) == listed else {
            sourceChecks[id] = nil
            return
        }
        sourceChecks[id] = SourceCheck(checkedAt: .now, outcome: outcome)
    }

    /// Catalogue firmwares known to report this identity once installed.
    func entries(matching product: String) -> [CatalogueEntry] {
        entries.filter { $0.product == product }
    }

    /// Downloads the published list, or builds it here if that list can't be used.
    ///
    /// A refresh asked for while one is running waits for that one, so a second pull to refresh
    /// doesn't end at once, which can leave the list stuck pulled down.
    func refresh() async {
        if let running {
            await running.value
            return
        }
        let refresh = Task { await fetchList() }
        running = refresh
        await refresh.value
        running = nil
    }

    /// The refresh under way, which a second one waits for.
    @ObservationIgnored private var running: Task<Void, Never>?

    /// Downloads the published list, or builds it here if that list can't be used.
    ///
    /// A refresh that fails only says so when the saved list is more than a day old, as one that
    /// fresh is as good as the published one, and a cancelled refresh says nothing.
    private func fetchList() async {
        isRefreshing = true
        errorMessage = nil
        defer { isRefreshing = false }
        do {
            let built: MergedCatalogue
            do {
                built = try await PublishedList(fetch: Network.fetch).load()
            } catch PublishedList.Failure.unusable {
                // Building it here makes about 90 GitHub requests, so only when the list is there but
                // can't be used, not when the network's down.
                // Not The Firmware Hub's, which asks to be read once a day for everyone, not by each
                // phone: its firmwares are kept from the list saved before.
                built = try await CatalogueBuilder(fetch: Network.fetch, readsTheHub: false)
                    .build(after: catalogue)
            }
            catalogue = Self.forTheFM1(Self.correctingTestFlags(of: built))
            // The lists may have caught up; pages check their sources again when opened.
            sourceChecks = [:]
            if let data = try? JSONEncoder().encode(built) {
                try? data.write(to: cacheURL, options: .atomic)
            }
        } catch is CancellationError {
            return
        } catch {
            Self.log.error("Refreshing the firmware list failed: \(String(describing: error), privacy: .public)")
            if let catalogue {
                if catalogue.builtAt < .now.addingTimeInterval(-24 * 60 * 60) {
                    errorMessage = "Couldn't refresh; showing the list saved earlier."
                }
            } else {
                errorMessage = "Couldn't fetch the firmware list. Check your connection and try again."
            }
        }
    }

    private static let log = Logger(subsystem: "dev.drewr.fmswitch", category: "catalogue")

    private func loadCached() {
        guard let data = try? Data(contentsOf: cacheURL),
            var cached = try? JSONDecoder().decode(MergedCatalogue.self, from: data)
        else { return }
        // Lists saved before 17 October 2026 could hold an ID twice, which shows as a blank row.
        var seenIDs: Set<String> = []
        cached.entries = cached.entries.filter { seenIDs.insert($0.id).inserted }
        catalogue = Self.forTheFM1(Self.correctingTestFlags(of: cached))
    }

    /// The list without builds for other devices, which lists built before 17 November 2026 have,
    /// or firmwares whose package is for another device.
    static func forTheFM1(_ catalogue: MergedCatalogue) -> MergedCatalogue {
        var catalogue = catalogue
        catalogue.entries = catalogue.entries
            .filter { $0.packageFacts?.isForAnotherDevice != true }
            .map { $0.onlyForTheFM1() }
        return catalogue
    }

    /// The list, with The Firmware Hub's test flag kept only for versions that look like tests,
    /// and untagged builds marked as tests and shortened to their commit's first seven characters.
    ///
    /// The hub marks every version before 1.0 as a beta, and lists built before the app knew that
    /// still carry its flag, so a card would say Test version until the page checked GitHub. Lists
    /// built before 30 October 2026 also give an untagged build's whole commit as a stable version.
    static func correctingTestFlags(of catalogue: MergedCatalogue) -> MergedCatalogue {
        var catalogue = catalogue
        catalogue.entries = catalogue.entries.map { entry in
            guard entry.packageOrigin == .hub || entry.packageOrigin == nil else { return entry }
            var entry = entry
            if let version = entry.version, ReleaseVersion.isCommit(version) {
                entry.version = ReleaseVersion.asListed(version)
                entry.beta = true
            } else if entry.beta {
                entry.beta = entry.version.map(ReleaseVersion.looksLikePreRelease) ?? false
            }
            return entry
        }
        return catalogue
    }
}

/// The latest check of a firmware's own source for a newer release.
struct SourceCheck: Equatable {
    enum Outcome: Equatable {
        case newer(CatalogueEntry)
        /// The listed release is the newest, with its builds filled in if it has several.
        case current(CatalogueEntry)
        case failed
    }

    var checkedAt: Date
    /// Nil while the check is running.
    var outcome: Outcome?
}

/// Plain HTTP GETs that bypass the URL cache and treat non-2xx answers as failures.
enum Network {
    struct BadStatus: LocalizedError {
        var code: Int

        var errorDescription: String? {
            code == 404 ? "not found (refresh the list for the latest release)" : "HTTP \(code)"
        }
    }

    @Sendable
    static func fetch(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw BadStatus(code: http.statusCode)
        }
        return data
    }
}

enum AppDirectories {
    /// Application Support, created on first use.
    ///
    /// Kept out of iCloud backups (it is a re-downloadable cache).
    static let support: URL = {
        let url = URL.applicationSupportDirectory.appending(path: "FMSwitch", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutableURL = url
        try? mutableURL.setResourceValues(values)
        return url
    }()
}
