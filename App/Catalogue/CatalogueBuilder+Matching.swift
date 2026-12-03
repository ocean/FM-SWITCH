import Foundation

/// Telling whether firmwares in two lists are the same one.
extension CatalogueBuilder {
    /// The same firmware: a shared GitHub repository (other than `ignoringRepos`), or the same name
    /// once punctuation is ignored.
    static func matches(
        _ entry: CatalogueEntry, _ listed: EditorListing.Entry, ignoringRepos: Set<String> = []
    ) -> Bool {
        sharesRepo(entry, listed.links, ignoring: ignoringRepos)
            || normalisedName(entry.name) == normalisedName(listed.name)
    }

    /// The same firmware as one in another list: a shared GitHub repository (other than
    /// `ignoringRepos`), the same name once punctuation is ignored, or a shared project site when
    /// the names start the same way.
    ///
    /// A name matches any of its " / " alternatives, as "FANTASMA / Pelucco" does Fantasma. A site
    /// matches a page under it, as baudgirl.com does baudgirl.com/work/FM-1+VA. A site alone isn't
    /// enough, as one can host several firmwares: designburgapps.com has OberVave and FM-1 Doom.
    static func matches(
        _ entry: CatalogueEntry, links: [CatalogueLink], name: String, ignoringRepos: Set<String> = []
    ) -> Bool {
        if sharesRepo(entry, links, ignoring: ignoringRepos) { return true }
        let names = name.components(separatedBy: " / ")
        if names.map(normalisedName).contains(normalisedName(entry.name)) { return true }
        guard names.contains(where: { firstWord($0) == firstWord(entry.name) }) else { return false }
        let ours = entry.links.filter(isProjectSite).map(\.comparable)
        let theirs = links.filter(isProjectSite).map(\.comparable)
        return ours.contains { site in theirs.contains { isSameSite(site, $0) } }
    }

    /// A name's first word, in lowercase letters and numbers, e.g. "baud" for "Baud Girl (FM-1+VA)".
    static func firstWord(_ name: String) -> String {
        normalisedName(name.split(separator: " ").first.map(String.init) ?? "")
    }

    /// The same address, or one a page under the other.
    ///
    /// Not across a GitHub Pages host, which one person's projects share.
    static func isSameSite(_ first: String, _ second: String) -> Bool {
        if first == second { return true }
        let (shorter, longer) = first.count < second.count ? (first, second) : (second, first)
        return !shorter.hasSuffix("github.io") && longer.hasPrefix(shorter + "/")
    }

    /// A GitHub repository both name, other than `ignoring`.
    ///
    /// When both link to a repository on github.com, only those count: a GitHub Pages site, such as
    /// genkigenki.github.io/smk37, can host several firmwares, each with its own repository.
    static func sharesRepo(
        _ entry: CatalogueEntry, _ links: [CatalogueLink], ignoring: Set<String> = []
    ) -> Bool {
        let ours = repos(of: entry).subtracting(ignoring)
        let theirs = Set(repos(in: links)).subtracting(ignoring)
        let ourCode = ours.intersection(
            repos(in: entry.links.filter(isOnGitHub)) + (entry.repo.map { [$0.lowercased()] } ?? []))
        let theirCode = theirs.intersection(repos(in: links.filter(isOnGitHub)))
        if !ourCode.isEmpty, !theirCode.isEmpty { return !ourCode.isDisjoint(with: theirCode) }
        return !ours.isDisjoint(with: theirs)
    }

    static func isOnGitHub(_ link: CatalogueLink) -> Bool {
        link.url.host()?.lowercased() == "github.com"
    }

    /// The GitHub repositories an entry links to, or names, as "owner/name" in lowercase.
    static func repos(of entry: CatalogueEntry) -> Set<String> {
        var links = entry.links
        if let repo = entry.repo, let url = URL(string: "https://github.com/\(repo)") {
            links.append(CatalogueLink(label: "", url: url))
        }
        return Set(repos(in: links))
    }

    /// The GitHub repositories links point at, including through GitHub Pages, as "owner/name".
    static func repos(in links: [CatalogueLink]) -> [String] {
        PackageDiscovery.gitHubRepos(in: links).map { "\($0.owner)/\($0.name)".lowercased() }
    }

    /// A link that identifies one project: not GitHub (matched by repository instead), nor a
    /// community or video site that hosts many.
    static func isProjectSite(_ link: CatalogueLink) -> Bool {
        guard let host = link.url.host()?.lowercased() else { return false }
        let shared = [
            "github.com", "reddit.com", "youtube.com", "youtu.be", "discord.gg", "discord.com", "instagram.com",
            "fm1-editor.com", "thefirmwarehub.com",
        ]
        return !shared.contains { host == $0 || host.hasSuffix(".\($0)") }
    }

    static func normalisedName(_ name: String) -> String {
        name.lowercased().filter { $0.isLetter || $0.isNumber }
    }
}
