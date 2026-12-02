import Foundation

/// The Firmware Hub's catalogue (`https://thefirmwarehub.com/catalog.json`), rebuilt from each
/// project's latest GitHub release and mirrored on the hub with SHA-256 hashes.
struct HubFeed: Decodable, Sendable {
    static let defaultURL = URL(literal: "https://thefirmwarehub.com/catalog.json")

    /// When the hub last rebuilt the catalogue, e.g. "2026-10-14 20:00 UTC".
    var updated: String?
    var firmwares: [Firmware]

    static func decode(_ data: Data) throws -> Self {
        try JSONDecoder().decode(Self.self, from: data)
    }

    /// The feed's entries, with package paths resolved against the feed's address.
    func entries(relativeTo feedURL: URL = Self.defaultURL) -> [CatalogueEntry] {
        firmwares.map { $0.entry(relativeTo: feedURL) }
    }

    struct Firmware: Decodable, Sendable {
        var id: String
        var name: String
        var author: String?
        var kinds: [String]
        var what: String?
        var version: String
        var date: String?
        var beta: Bool
        var pkg: String
        var product: String
        var size: Int
        var sha256: String
        var loader: String?
        var site: String?
        var source: String?
        var release: String?
        var editor: String?
        var play: String?
        var repo: String?
        var stars: Int?
        var installs: Int?
        var chip: String?
        var provenance: HubBuildRecord?
        /// The picture its author gave the hub, as a path from the feed's address.
        var card: String?

        enum CodingKeys: String, CodingKey {
            case id, name, author, what, version, date, beta, pkg, product, size, sha256, loader, site, source, release,
                editor, play, repo, stars, installs, chip, provenance, card, ambient
            case kinds = "kind"
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            name = try container.decode(String.self, forKey: .name)
            author = try container.decodeIfPresent(String.self, forKey: .author)
            if let list = try? container.decode([String].self, forKey: .kinds) {
                kinds = list
            } else {
                kinds = (try? container.decode(String.self, forKey: .kinds)).map { [$0] } ?? []
            }
            let markedAmbient = (try? container.decodeIfPresent(Bool.self, forKey: .ambient)) ?? false
            if markedAmbient, !kinds.contains("ambient") { kinds.append("ambient") }
            what = try container.decodeIfPresent(String.self, forKey: .what)
            version = try container.decode(String.self, forKey: .version)
            date = try container.decodeIfPresent(String.self, forKey: .date)
            beta = try container.decodeIfPresent(Bool.self, forKey: .beta) ?? false
            pkg = try container.decode(String.self, forKey: .pkg)
            product = try container.decode(String.self, forKey: .product)
            size = try container.decode(Int.self, forKey: .size)
            sha256 = try container.decode(String.self, forKey: .sha256)
            loader = try container.decodeIfPresent(String.self, forKey: .loader)
            site = try container.decodeIfPresent(String.self, forKey: .site)
            source = try container.decodeIfPresent(String.self, forKey: .source)
            release = try container.decodeIfPresent(String.self, forKey: .release)
            editor = try container.decodeIfPresent(String.self, forKey: .editor)
            play = try container.decodeIfPresent(String.self, forKey: .play)
            repo = try container.decodeIfPresent(String.self, forKey: .repo)
            stars = try container.decodeIfPresent(Int.self, forKey: .stars)
            installs = try? container.decodeIfPresent(Int.self, forKey: .installs)
            chip = try? container.decodeIfPresent(String.self, forKey: .chip)
            provenance = try? container.decodeIfPresent(HubBuildRecord.self, forKey: .provenance)
            card = try? container.decodeIfPresent(String.self, forKey: .card)
        }

        /// The build record, when it's one the hub counts: checked, for this package, and naming a
        /// full commit.
        var sourceBuild: SourceBuild? {
            guard let provenance, provenance.isVerified,
                provenance.sha256.lowercased() == sha256.lowercased(),
                provenance.commit.count == 40, provenance.commit.allSatisfy(\.isHexDigit)
            else { return nil }
            return SourceBuild(
                sha256: provenance.sha256.lowercased(),
                repo: provenance.repo,
                commit: provenance.commit.lowercased(),
                run: provenance.run.flatMap(URL.init(string:)))
        }

        func entry(relativeTo feedURL: URL) -> CatalogueEntry {
            let labelled: [(String, String?)] = [
                ("Project site", site),
                ("Source code", source),
                ("Release", release),
                ("Editor", editor),
                ("Try it in the browser", play),
                ("On The Firmware Hub", URL(string: "/#fw-\(id)", relativeTo: feedURL)?.absoluteString),
            ]
            var links: [CatalogueLink] = []
            for (label, address) in labelled {
                guard let address, let url = URL(string: address), url.scheme != nil else { continue }
                let link = CatalogueLink(label: label, url: url)
                if !links.contains(where: { $0.comparable == link.comparable }) {
                    links.append(link)
                }
            }
            var entry = CatalogueEntry(
                id: id,
                name: name,
                author: author,
                kinds: kinds,
                what: what,
                version: ReleaseVersion.asListed(version),
                date: date,
                // An untagged build is a test, even when the hub doesn't flag it.
                beta: ReleaseVersion.isCommit(version) || beta && ReleaseVersion.looksLikePreRelease(version),
                packageURL: URL(string: pkg, relativeTo: feedURL)?.absoluteURL,
                packageOrigin: .hub,
                product: product,
                size: size,
                sha256: sha256,
                loader: loader,
                links: links,
                repo: repo,
                listing: .hub,
                stars: stars
            )
            entry.sourceBuild = sourceBuild
            entry.installs = installs
            entry.flashChip = chip.flatMap(HubFlashChip.init(rawValue:))
            entry.hubCard = card.flatMap { URL(string: $0, relativeTo: feedURL)?.absoluteURL }
            return entry
        }
    }
}

/// The Firmware Hub's record of how a package was built, from a signed GitHub attestation.
struct HubBuildRecord: Decodable, Sendable {
    var sha256: String
    var repo: String
    var commit: String
    var run: String?
    /// Whether the hub checked the record's signature.
    var isVerified: Bool

    enum CodingKeys: String, CodingKey {
        case sha256, repo, commit, run
        case isVerified = "verified"
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sha256 = try container.decode(String.self, forKey: .sha256)
        repo = try container.decode(String.self, forKey: .repo)
        commit = try container.decode(String.self, forKey: .commit)
        run = try container.decodeIfPresent(String.self, forKey: .run)
        isVerified = try container.decodeIfPresent(Bool.self, forKey: .isVerified) ?? false
    }
}
