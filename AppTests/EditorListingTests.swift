import Foundation
import Testing

@testable import FMSwitch

/// Reading fm1-editor.com's firmware page, and matching its firmwares with the other lists'.
struct EditorListingTests {
    /// A firmware as the page has shown it since late November 2026: its main link, then a menu.
    static func article(_ anchor: String, _ name: String, links: [String]) -> String {
        let items = links.dropFirst().map { #"<li><a href="\#($0)"><span>Link ↗</span></a></li>"# }
        return """
            <article class="firmware-entry synthwave-panel" id="\(anchor)" data-updated="2026-11-24">
              <div class="firmware-body"><div class="firmware-head"><div class="firmware-head-text">
                <h2 class="firmware-title" id="firmware-\(anchor)"><a href="#\(anchor)">\(name)</a></h2>
              </div></div>
              <div class="firmware-links">
                <a class="hero-action firmware-link firmware-link-main" href="\(links[0])"
                  ><svg><use href="#icon-download" /></svg><span>Install ↗</span></a>
                <details class="firmware-link-menu">
                  <summary class="hero-action firmware-link firmware-link-more">More</summary>
                  <ul class="firmware-menu">\(items.joined())</ul>
                </details>
              </div></div>
            </article>
            """
    }

    @Test func readsTheLinksInTheBoxAndItsMenu() {
        let html = Self.article(
            "compas",
            "Compás",
            links: ["https://thebigbeat.app/compas/install/", "https://github.com/TexasRADIO/compas-firmware"])
        #expect(
            EditorListing(html: html).entries.first?.links.map(\.url.absoluteString) == [
                "https://thebigbeat.app/compas/install/", "https://github.com/TexasRADIO/compas-firmware",
            ])
    }

    @Test func keepsApartTwoFirmwaresFromOneRepository() {
        let repo = "https://github.com/thomasgregorymarsden-code/Felucca-opx"
        let html =
            Self.article("opx", "OPX", links: ["https://thomasgregorymarsden-code.github.io/Felucca-opx/", repo])
            + Self.article(
                "opx-solo",
                "OPX Solo",
                links: ["https://thomasgregorymarsden-code.github.io/Felucca-opx/opx-solo/", repo])
        let merged = CatalogueBuilder.merge(
            hub: [], editor: EditorListing(html: html).entries, editorURL: EditorListing.defaultURL)
        #expect(merged.map(\.name) == ["OPX", "OPX Solo"])
    }

    @Test func keepsApartFirmwaresWithTheirOwnRepositoriesOnOneSite() {
        let simulator = URL(string: "https://genkigenki.github.io/smk37/vector37-sim/")!
        let vector37 = CatalogueEntry(
            id: "vector37",
            name: "Vector37",
            links: [CatalogueLink(label: "Try it", url: simulator)],
            repo: "genkigenki/Vector37",
            listing: .hub
        )
        let html = Self.article(
            "speak37",
            "Speak37",
            links: ["https://genkigenki.github.io/smk37/", "https://github.com/genkigenki/Speak37"])
        let merged = CatalogueBuilder.merge(
            hub: [vector37], editor: EditorListing(html: html).entries, editorURL: EditorListing.defaultURL)
        #expect(merged.map(\.id) == ["vector37", "fm1-editor-speak37"])
    }
}
