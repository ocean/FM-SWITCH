import Foundation

extension PackageDiscovery {
    /// The first install page the firmware's own site links, for one that publishes no package.
    func installerLink(links: [CatalogueLink]) async -> CatalogueLink? {
        for page in Self.projectPages(in: links).prefix(2) {
            guard let data = try? await fetch(page), let html = String(data: data, encoding: .utf8) else { continue }
            guard let url = Self.installPageLinks(in: HTML.withoutComments(html), pageURL: page).first else {
                continue
            }
            if links.contains(where: { $0.url == url }) { return nil }
            return CatalogueLink(label: "Installer", url: url)
        }
        return nil
    }

    /// The pages of a firmware's own site: not GitHub (read through its API instead), nor the
    /// lists' pages, which name every firmware's files.
    static func projectPages(in links: [CatalogueLink]) -> [URL] {
        let lists = ["github.com", "fm1-editor.com", "mutant.cloud", "thefirmwarehub.com"]
        return links.map(\.url).filter { url in
            let host = url.host()?.lowercased() ?? ""
            let isList = lists.contains { host == $0 || host.hasSuffix(".\($0)") }
            return !isList && url.pathExtension.lowercased() != "zip"
        }
    }
}
