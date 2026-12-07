import Foundation

/// One firmware in the merged list, from The Firmware Hub, fm1-editor.com, aroum's FM1 Resource
/// Hub, mutant.cloud, or several of them.
///
/// Hub entries always carry a package with a size and SHA-256. Entries found only on
/// fm1-editor.com get their package from wherever it can be discovered (a GitHub release,
/// the publisher's own release list, or a link on the project page), so the package, its
/// checksum and the identity it reports may be unknown until it is downloaded.
struct CatalogueEntry: Codable, Sendable, Identifiable, Hashable {
    /// Which lists the firmware appears on.
    struct Listing: OptionSet, Codable, Sendable, Hashable {
        let rawValue: Int

        static let hub = Self(rawValue: 1 << 0)
        static let editor = Self(rawValue: 1 << 1)
        static let resourceHub = Self(rawValue: 1 << 2)
        static let mutantCloud = Self(rawValue: 1 << 3)
    }

    /// Where the package link came from.
    enum PackageOrigin: String, Codable, Sendable, Hashable {
        /// The Firmware Hub, with a size and SHA-256. Its terms ask for packages from their makers
        /// instead, so the app no longer downloads from it: lists built since 10 November 2026
        /// give it with no package, for a firmware whose maker doesn't publish the hub's package.
        case hub
        /// An asset on the project's GitHub release.
        case githubRelease
        /// The publisher's own release list (e.g. Baud Girl's), with a SHA-256.
        case publisherManifest
        /// A `.fwsc` file the project publishes outside a release: linked from its web page, with no
        /// published checksum, or kept in its repository, matching the hub's.
        case projectPage
        /// M-VAVE's own download, checked against the known official hash.
        case mvave
    }

    /// Where a description came from, when not from one of the firmware lists.
    enum DescriptionSource: String, Codable, Sendable, Hashable {
        /// The project's description on GitHub, in its author's words.
        case gitHub
    }

    /// One of several packages a release offers, e.g. Melodee's standard and "1core" builds.
    struct Build: Codable, Sendable, Hashable {
        /// What sets this build apart, from its file name: "1core", "bluetooth", or "standard".
        var name: String
        var url: URL
        var size: Int?
        var sha256: String?

        init(name: String, url: URL, size: Int? = nil, sha256: String? = nil) {
            self.name = name
            self.url = url
            self.size = size
            self.sha256 = sha256?.lowercased()
        }
    }

    var id: String
    var name: String
    var author: String?
    /// Categories such as "synth", "groove" or "drums".
    var kinds: [String]
    /// The description.
    var what: String?
    /// Where ``what`` came from, or nil for a firmware list's own description.
    var whatSource: DescriptionSource?
    var version: String?
    /// The release date (yyyy-mm-dd).
    var date: String?
    var beta: Bool
    var packageURL: URL?
    var packageOrigin: PackageOrigin?
    /// The identity the device reports once installed, e.g. `FM-1_916`, when known in advance.
    var product: String?
    var size: Int?
    var sha256: String?
    /// Set to "mvave" when the firmware has to be installed from the official firmware.
    var loader: String?
    var links: [CatalogueLink]
    var repo: String?
    var listing: Listing
    /// M-VAVE's own firmware.
    var isOfficial: Bool
    /// The builds the release offers, when there's more than one; nil until known.
    var builds: [Build]?
    /// The build `packageURL` points at, when the release has several and it's known which.
    var build: String?
    /// The release's page, with its notes.
    var releaseURL: URL?
    /// The release on the other track, when the source has one to pick instead: the stable release
    /// beside a test one, or a test release newer than the stable one.
    var otherRelease: OtherRelease?
    /// The project's star count, as the firmware lists give it.
    var stars: Int?
    /// How many times it's been installed from The Firmware Hub's site, as the hub counts them.
    var installs: Int?
    /// The licence, as aroum's FM1 Resource Hub or mutant.cloud gives it, e.g. "Open Source (GPL-3.0-only)".
    var licence: String?
    /// How The Firmware Hub's package was built, when GitHub signed a record of it.
    var sourceBuild: SourceBuild?
    /// Which of the FM-1's flash chips the firmware knows, as The Firmware Hub lists it, or nil when
    /// it doesn't say.
    var flashChip: HubFlashChip?
    /// The picture of the firmware its author gave The Firmware Hub, shown when the README has none.
    var hubCard: URL?
    /// The other IDs it has had, or would have from one list alone, so what the app keeps under
    /// one of them (stars, saved firmwares' pages) can follow it; nil when there are none.
    var formerIDs: [String]?
    /// What its package says about itself, once fm1-catalogue has read it.
    var packageFacts: PackageFacts?

    /// Whether the package offered was built from the project's source by GitHub Actions, as a
    /// signed record says, and not on someone's own computer.
    ///
    /// The record is for one file, so a newer release found at the firmware's source doesn't
    /// count until The Firmware Hub has checked its record too.
    var isBuiltFromSource: Bool {
        sourceBuild != nil && sourceBuild?.sha256 == sha256
    }

    init(
        id: String,
        name: String,
        author: String? = nil,
        kinds: [String] = [],
        what: String? = nil,
        version: String? = nil,
        date: String? = nil,
        beta: Bool = false,
        packageURL: URL? = nil,
        packageOrigin: PackageOrigin? = nil,
        product: String? = nil,
        size: Int? = nil,
        sha256: String? = nil,
        loader: String? = nil,
        links: [CatalogueLink] = [],
        repo: String? = nil,
        listing: Listing,
        isOfficial: Bool = false,
        stars: Int? = nil,
        licence: String? = nil
    ) {
        self.id = id
        self.name = name
        self.author = author
        self.kinds = kinds
        self.what = what
        self.version = version
        self.date = date
        self.beta = beta
        self.packageURL = packageURL
        self.packageOrigin = packageOrigin
        self.product = product
        self.size = size
        self.sha256 = sha256?.lowercased()
        self.loader = loader
        self.links = links
        self.repo = repo
        self.listing = listing
        self.isOfficial = isOfficial
        self.stars = stars
        self.licence = licence
    }

    /// True when the official firmware has to be running before this one can be installed.
    var requiresOfficialFirmware: Bool {
        loader?.lowercased() == "mvave"
    }

    var isDownloadable: Bool { packageURL != nil && packageOrigin != .hub }

    /// True when the publisher (or the hub) states the package's SHA-256.
    var hasPublishedChecksum: Bool { sha256 != nil }

    /// True when the release has several builds and none is chosen yet, so saving has to wait.
    var needsBuildChoice: Bool { (builds?.count ?? 0) > 1 && build == nil }

    /// The entry pointing at the named build, or unchanged if there's no such build.
    func choosing(build name: String) -> Self {
        guard let chosen = builds?.first(where: { $0.name == name }) else { return self }
        var entry = self
        // The identity the list gives belongs to its own build; another build may report another.
        if chosen.sha256 == nil || chosen.sha256 != sha256 { entry.product = nil }
        entry.packageURL = chosen.url
        entry.packageOrigin = .githubRelease
        entry.size = chosen.size
        entry.sha256 = chosen.sha256
        entry.build = name
        return entry
    }
}

/// A package built from a project's source by GitHub Actions, which signed a record of the build
/// that The Firmware Hub checks.
struct SourceBuild: Codable, Sendable, Hashable {
    /// The package the record is for.
    var sha256: String
    /// The repository built, such as "llozd/bytemania".
    var repo: String
    /// The commit built, in full.
    var commit: String
    /// The build on GitHub Actions.
    var run: URL?

    /// The commit on GitHub.
    var commitURL: URL? { URL(string: "https://github.com/\(repo)/commit/\(commit)") }

    /// The commit as GitHub shortens it, such as "e670b35".
    var shortCommit: String { String(commit.prefix(7)) }
}

/// A labelled link shown on a firmware's page.
struct CatalogueLink: Codable, Sendable, Hashable {
    var label: String
    var url: URL

    init(label: String, url: URL) {
        self.label = label
        self.url = url
    }

    /// The address without scheme or trailing slash, for spotting the same link twice.
    var comparable: String {
        var text = url.absoluteString.lowercased()
        for prefix in ["https://", "http://", "www."] where text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
        }
        while text.hasSuffix("/") { text.removeLast() }
        return text
    }
}

extension CatalogueEntry {
    /// Records `id` as one of its other IDs, unless it's this one's or already recorded.
    mutating func addFormerID(_ id: String) {
        guard id != self.id, formerIDs?.contains(id) != true else { return }
        formerIDs = (formerIDs ?? []) + [id]
    }
}
