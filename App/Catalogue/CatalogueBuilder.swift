import Foundation

/// The merged firmware list: saved on the phone, and published as fm-1.drewr.dev/firmwares.json.
public struct MergedCatalogue: Codable, Sendable, Equatable {
    /// The format this code writes and reads.
    ///
    /// It's raised only when a change would break an app that reads the list: a field removed,
    /// renamed or given another meaning. Added fields keep it, as readers ignore what they don't
    /// know. An app refuses a list with a format newer than it knows.
    public static let currentFormat = 1

    /// The list's format; nil in lists saved before it was recorded, which are format 1.
    public var formatVersion: Int?
    /// When the list was built.
    public var builtAt: Date
    /// When The Firmware Hub last rebuilt its catalogue, as the hub writes it, e.g. "2026-10-14 20:00 UTC".
    var hubUpdated: String?
    var entries: [CatalogueEntry]
    /// Sources that couldn't be read on this refresh, in plain words.
    public var problems: [String]
    /// The credit The Firmware Hub's terms ask for when its list is passed on; nil in lists built
    /// before 10 November 2026.
    public var credit: String?

    /// How many firmwares the list has.
    public var count: Int { entries.count }
    /// How many of them have an install count, which only The Firmware Hub gives.
    public var installCounts: Int { entries.count { $0.installs != nil } }

    /// Whether an app that knows formats up to ``currentFormat`` can read it.
    public var isReadable: Bool { (formatVersion ?? 1) <= Self.currentFormat }
}

/// Builds the merged list: The Firmware Hub's catalogue, plus the firmwares on fm1-editor.com, in
/// aroum's FM1 Resource Hub and on mutant.cloud that it doesn't carry, with packages discovered for
/// those where possible.
public struct CatalogueBuilder: Sendable {
    typealias Fetch = PackageDiscovery.Fetch

    enum Failure: Error, LocalizedError {
        case nothingReachable

        var errorDescription: String? {
            "Couldn't reach The Firmware Hub, fm1-editor.com, aroum's FM1 Resource Hub or mutant.cloud."
        }
    }

    var hubURL = HubFeed.defaultURL
    var editorURL = EditorListing.defaultURL
    var resourceHubURL = ResourceHubListing.defaultURL
    var mutantCloudURL = MutantCloudListing.defaultURL
    let fetch: Fetch
    /// Whether to fill in missing descriptions from GitHub, at a request per firmware.
    let describesFromGitHub: Bool
    /// Whether to read The Firmware Hub's list, which its terms allow at most once a day.
    let readsTheHub: Bool
    /// Reads the `.fwsc` files on a Pages site built by a workflow.
    let pagesFiles: PagesFiles?
    /// Whether to download and read each package not read before, to leave out other devices'.
    let readsPackages: Bool

    /// - Parameters:
    ///   - fetch: Downloads an address, throwing for anything but success.
    ///   - describesFromGitHub: Fill in missing descriptions from each project's GitHub
    ///     description. It takes a GitHub API request per firmware, so it's for fm1-catalogue,
    ///     which has a token, not the app.
    ///   - readsTheHub: Read The Firmware Hub's list, and find where each of its packages' makers
    ///     publish them. It's for fm1-catalogue, which reads it once a day for everyone; an app
    ///     building the list itself keeps the hub's firmwares from the list it had.
    ///   - pagesFiles: Reads the `.fwsc` files on a project's GitHub Pages site, to find a package
    ///     published only there. It downloads a lot, so it's for fm1-catalogue.
    ///   - readsPackages: Download each package the previous list hadn't read, to learn what it's
    ///     built for and leave out other devices' firmwares. The first build reads them all, about
    ///     500 MB, so it's for fm1-catalogue.
    public init(
        fetch: @escaping @Sendable (URL) async throws -> Data,
        describesFromGitHub: Bool = false,
        readsTheHub: Bool = true,
        pagesFiles: PagesFiles? = nil,
        readsPackages: Bool = false
    ) {
        self.fetch = fetch
        self.describesFromGitHub = describesFromGitHub
        self.readsTheHub = readsTheHub
        self.pagesFiles = pagesFiles
        self.readsPackages = readsPackages
    }

    /// Fetches the lists and merges them, falling back on `previous` for packages that can't be
    /// found this time, and for the firmwares of a list that can't be read.
    ///
    /// Without reading The Firmware Hub, its firmwares and the date of its list are the previous
    /// list's.
    public func build(after previous: MergedCatalogue?) async throws -> MergedCatalogue {
        var built = try await build(previous: previous?.entries ?? [])
        if !readsTheHub { built.hubUpdated = previous?.hubUpdated }
        return built
    }

    /// Fetches the lists and merges them. `previous` supplies discovered packages to fall back
    /// on when a project's site or GitHub can't be reached this time, and the firmwares of a list
    /// that can't be read.
    func build(previous: [CatalogueEntry] = []) async throws -> MergedCatalogue {
        async let hubData = readsTheHub ? try? fetch(hubURL) : nil
        async let editorData = try? fetch(editorURL)
        async let resourceHubData = try? fetch(resourceHubURL)
        async let mutantCloudData = try? fetch(mutantCloudURL)
        let hub = await hubData.flatMap { try? HubFeed.decode($0) }
        // A list that reads as empty has most likely changed its layout, so counts as unread.
        let editor = await editorData.flatMap { String(data: $0, encoding: .utf8) }
            .map { html in EditorListing(html: html, pageURL: editorURL) }
            .flatMap { $0.entries.isEmpty ? nil : $0 }
        let resourceHub = await resourceHubData.flatMap { String(data: $0, encoding: .utf8) }
            .map { markdown in ResourceHubListing(markdown: markdown) }
            .flatMap { $0.entries.isEmpty ? nil : $0 }
        let mutantCloud = await mutantCloudData.flatMap { try? MutantCloudListing(json: $0) }
            .flatMap { $0.entries.isEmpty ? nil : $0 }

        var unread: CatalogueEntry.Listing = []
        var problems: [String] = []
        for (isRead, listing, name) in [
            (hub != nil || !readsTheHub, CatalogueEntry.Listing.hub, "The Firmware Hub"),
            (editor != nil, .editor, "fm1-editor.com"),
            (resourceHub != nil, .resourceHub, "aroum's FM1 Resource Hub"),
            (mutantCloud != nil, .mutantCloud, "mutant.cloud"),
        ] where !isRead {
            unread.insert(listing)
            problems.append("\(name) couldn't be read.")
        }
        guard hub != nil || editor != nil || resourceHub != nil || mutantCloud != nil else {
            throw Failure.nothingReachable
        }
        // The hub's firmwares go in first whether it's read or not, so they keep their IDs (and the
        // stars made with them) and install counts when other lists name them too.
        unread.remove(.hub)
        var hubEntries = Self.hubsOwn(previous)
        if let hub { hubEntries = await fromMakers(hub.entries(relativeTo: hubURL), previous: previous) }

        let fresh = Self.merge(
            mutantCloud: mutantCloud?.entries ?? [],
            into: Self.merge(
                resourceHub: resourceHub?.entries ?? [],
                into: Self.merge(hub: hubEntries, editor: editor?.entries ?? [], editorURL: editorURL)
            )
        )
        let merged = Self.carry(previous, listedOnlyBy: unread, into: fresh)
        let previousByID = Dictionary(previous.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let resolved = await discoverPackages(for: merged, previous: previousByID)
        var described = describesFromGitHub ? await describe(resolved, previous: previousByID) : resolved
        if readsPackages { described = await readingPackages(described, previous: previousByID) }
        return MergedCatalogue(
            formatVersion: MergedCatalogue.currentFormat,
            builtAt: .now,
            hubUpdated: hub?.updated,
            entries: Self.keepingFormerIDs(of: previous, in: KindWords.filled(described)),
            problems: problems,
            credit: ListCredit.plain
        )
    }

    /// Finds packages for the firmwares that have none, falling back on the previous list's.
    func discoverPackages(for merged: [CatalogueEntry], previous previousByID: [String: CatalogueEntry]) async
        -> [CatalogueEntry]
    {
        let discovery = PackageDiscovery(fetch: fetch)
        let makers = MakerPackage(fetch: fetch, pagesFiles: pagesFiles)
        return await withTaskGroup(of: (Int, CatalogueEntry).self) { group in
            // The hub's firmwares keep the package it lists, or none.
            for (index, entry) in merged.enumerated() where entry.packageURL == nil && entry.packageOrigin != .hub {
                group.addTask {
                    if let found = await discovery.discover(
                        name: entry.name, links: entry.links, isOfficial: entry.isOfficial)
                    {
                        return (index, Self.apply(found, to: entry))
                    }
                    // A package a list gives the checksum of can be on its project's Pages site.
                    if let repo = entry.repo, let sha256 = entry.sha256?.lowercased(),
                        let url = await makers.pagesFile(repo: repo, sha256: sha256, size: entry.size)
                    {
                        var entry = entry
                        entry.packageURL = url
                        entry.packageOrigin = .projectPage
                        return (index, entry)
                    }
                    let kept = Self.fallBack(entry, to: previousByID[entry.id])
                    guard kept.packageURL == nil, let installer = await discovery.installerLink(links: entry.links)
                    else { return (index, kept) }
                    var linked = kept
                    linked.links.append(installer)
                    return (index, linked)
                }
            }
            var entries = merged
            for await (index, entry) in group {
                entries[index] = entry
            }
            return entries
        }
    }

    // MARK: - Descriptions.

    /// Fills in firmwares without a description from their GitHub repository's description,
    /// falling back on the previous list's when GitHub can't be reached.
    func describe(_ entries: [CatalogueEntry], previous: [String: CatalogueEntry]) async -> [CatalogueEntry] {
        let repos = entries.map(Self.describingRepo)
        let counts = repos.compactMap(\.self).reduce(into: [:]) { $0[$1, default: 0] += 1 }
        return await withTaskGroup(of: (Int, String?).self) { group in
            for (index, entry) in entries.enumerated() where entry.what == nil {
                // A repository several firmwares share describes none of them in particular.
                guard let repo = repos[index], counts[repo] == 1 else { continue }
                group.addTask {
                    let url = URL(literal: "https://api.github.com/repos").appending(path: repo)
                    guard let data = try? await fetch(url) else {
                        let earlier = previous[entry.id]
                        return (index, earlier?.whatSource == .gitHub ? earlier?.what : nil)
                    }
                    return (index, try? JSONDecoder().decode(GitHubRepository.self, from: data).description)
                }
            }
            var described = entries
            for await (index, description) in group {
                guard let text = description?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
                else { continue }
                described[index].what = text
                described[index].whatSource = .gitHub
            }
            return described
        }
    }

    /// The GitHub repository whose description describes the firmware, as "owner/name".
    ///
    /// It's the listed repository, or the first github.com link. Not one inferred from a GitHub
    /// Pages site, which can be a shared page for several firmwares.
    static func describingRepo(of entry: CatalogueEntry) -> String? {
        if let repo = entry.repo { return repo.lowercased() }
        let gitHubLinks = entry.links.filter { $0.url.host()?.lowercased() == "github.com" }
        return PackageDiscovery.gitHubRepos(in: gitHubLinks).first.map { "\($0.owner)/\($0.name)".lowercased() }
    }

    // MARK: - Merging.

    /// Hub entries, enriched with what fm1-editor.com adds, then the editor's extra firmwares.
    static func merge(hub: [CatalogueEntry], editor: [EditorListing.Entry], editorURL: URL) -> [CatalogueEntry] {
        var entries = hub
        // A repository several of the editor's firmwares link to (OPX and OPX Solo) doesn't say
        // which is which.
        let repoCounts = editor.flatMap { Set(repos(in: $0.links)) }.reduce(into: [:]) { $0[$1, default: 0] += 1 }
        let sharedRepos = Set(repoCounts.filter { $0.value > 1 }.keys)
        for listed in editor {
            var components = URLComponents(url: editorURL, resolvingAgainstBaseURL: true)
            components?.fragment = listed.anchor
            let pageLink = CatalogueLink(label: "fm1-editor.com listing", url: components?.url ?? editorURL)
            if let index = entries.firstIndex(where: { matches($0, listed, ignoringRepos: sharedRepos) }) {
                var entry = entries[index]
                entry.listing.insert(.editor)
                entry.addFormerID("fm1-editor-\(listed.anchor)")
                if entry.what == nil { entry.what = listed.blurb }
                if entry.author == nil { entry.author = listed.author }
                if entry.stars == nil { entry.stars = listed.stars }
                for link in listed.links + [pageLink]
                where !entry.links.contains(where: { $0.comparable == link.comparable }) {
                    entry.links.append(link)
                }
                entries[index] = entry
            } else {
                let isOfficial = isOfficialV15(listed)
                let id = isOfficial ? "mvave-official" : "fm1-editor-\(listed.anchor)"
                // Each entry needs its own ID: two the same would show as a blank row.
                guard !entries.contains(where: { $0.id == id }) else { continue }
                entries.append(
                    CatalogueEntry(
                        id: id,
                        name: isOfficial ? "M-VAVE official firmware" : listed.name,
                        author: listed.author,
                        what: listed.blurb,
                        version: listed.latest,
                        date: listed.updated,
                        links: listed.links + [pageLink],
                        listing: .editor,
                        isOfficial: isOfficial,
                        stars: listed.stars
                    ))
            }
        }
        return entries
    }

    /// A name as an ID: lowercase letters and numbers without accents, joined by hyphens, and
    /// without a version at the end, so "Compás 1.3" is "compas" and keeps it in the next release.
    static func slug(_ name: String) -> String {
        let unversioned = name.replacing(#/\s+[vV]?\d+(\.\d+)+$|\s+[vV]\d+$/#, with: "")
        return legacySlug(unversioned.folding(options: .diacriticInsensitive, locale: Locale(identifier: "en")))
    }

    /// A name as an ID as lists built before 2 December 2026 made it: "comp-s-1-3" for "Compás 1.3".
    static func legacySlug(_ name: String) -> String {
        name.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) || !$0.isASCII })
            .joined(separator: "-")
    }

    /// Whether an editor listing is M-VAVE's V15: the "stock" entry, or one linking to m-vave.com.
    ///
    /// M-VAVE's open-source firmware (FM1 Open) links there too, but isn't V15, so it's listed as
    /// a firmware of its own.
    static func isOfficialV15(_ listed: EditorListing.Entry) -> Bool {
        if listed.anchor == "stock" { return true }
        let isOpen = [listed.anchor, listed.name].contains { $0.localizedCaseInsensitiveContains("open") }
        return !isOpen && listed.links.contains { $0.url.host()?.contains("m-vave.com") == true }
    }

    static func apply(_ found: DiscoveredPackage, to entry: CatalogueEntry) -> CatalogueEntry {
        var entry = entry
        entry.packageURL = found.url
        entry.packageOrigin = found.origin
        entry.version = found.version.map(ReleaseVersion.asListed) ?? entry.version
        entry.date = found.date ?? entry.date
        entry.beta = entry.beta || found.beta
        entry.product = found.product
        entry.size = found.size
        entry.sha256 = found.sha256
        entry.builds = found.builds
        entry.build = nil
        entry.releaseURL = found.releaseURL ?? entry.releaseURL
        return entry
    }

    /// Keeps the package found on an earlier refresh when discovery fails this time.
    ///
    /// A package linked from a project page isn't kept: its page can stop linking it, or an
    /// earlier list could have taken it from a page naming another firmware's files.
    static func fallBack(_ entry: CatalogueEntry, to previous: CatalogueEntry?) -> CatalogueEntry {
        // A firmware that isn't M-VAVE's official one never keeps their package, as an earlier list
        // could give it to their open firmware.
        guard let previous, previous.packageURL != nil, previous.packageOrigin != .projectPage,
            entry.isOfficial || previous.packageOrigin != .mvave
        else {
            return entry
        }
        var entry = entry
        entry.packageURL = previous.packageURL
        entry.packageOrigin = previous.packageOrigin
        entry.version = previous.version
        entry.date = previous.date
        entry.beta = previous.beta
        entry.product = previous.product
        entry.size = previous.size
        entry.sha256 = previous.sha256
        return entry
    }
}
