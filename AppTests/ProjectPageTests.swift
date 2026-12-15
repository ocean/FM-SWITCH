import Foundation
import Testing

@testable import FMSwitch

/// Packages and installers come from a firmware's own site, never from the lists' pages.
struct ProjectPageTests {
    private let site = URL(literal: "https://www.groove-os.com/")
    /// A list's page naming another firmware's package that shares a word with this one's name.
    private let listPage = """
        <a href="https://github.com/orion-musica/sobergroove/releases/download/v0.1.0-alpha/sobergroove.fwsc">Get</a>
        """

    private var links: [CatalogueLink] {
        [
            CatalogueLink(label: "Groove OS", url: site),
            CatalogueLink(
                label: "fm1-editor.com listing", url: URL(literal: "https://fm1-editor.com/firmware/#groove-os")),
            CatalogueLink(label: "mutant.cloud listing", url: URL(literal: "https://mutant.cloud/#/p/groove-os")),
        ]
    }

    @MainActor @Test func doesNotTakeAPackageFromTheListsPages() async throws {
        let package = try Data(contentsOf: #require(FirmwareLibrary.bundledOfficialURL))
        let page = Data(listPage.utf8)
        let discovery = PackageDiscovery { url in
            if url.pathExtension == "fwsc" { return package }
            return url.host() == site.host() ? Data() : page
        }
        #expect(await discovery.discover(name: "Groove OS", links: links) == nil)
    }

    @Test func linksTheInstallPageOfAFirmwareWithoutAPackage() async {
        let home = Data(#"<a href="/install">Install</a> <a href="/manual/install">How to</a>"#.utf8)
        let discovery = PackageDiscovery { _ in home }
        let installer = await discovery.installerLink(links: links)
        #expect(installer == CatalogueLink(label: "Installer", url: URL(literal: "https://www.groove-os.com/install")))
    }

    @Test func doesNotRepeatAnInstallPageAlreadyLinked() async {
        let home = Data(#"<a href="/install">Install</a>"#.utf8)
        let discovery = PackageDiscovery { _ in home }
        let installPage = CatalogueLink(label: "Install", url: URL(literal: "https://www.groove-os.com/install"))
        #expect(await discovery.installerLink(links: links + [installPage]) == nil)
    }

    @Test func doesNotKeepAPackageAnEarlierListFoundOnAPage() {
        let entry = CatalogueEntry(id: "fm1-editor-groove-os", name: "Groove OS", listing: .editor)
        var earlier = entry
        earlier.packageURL = URL(literal: "https://github.com/orion-musica/sobergroove/releases/download/v0.1/sg.fwsc")
        earlier.packageOrigin = .projectPage
        #expect(CatalogueBuilder.fallBack(entry, to: earlier).packageURL == nil)
    }
}
