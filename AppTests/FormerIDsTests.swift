import Foundation
import Testing

@testable import FMSwitch

/// Firmwares keep the IDs they've had, so the app can follow one whose ID changes.
struct FormerIDsTests {
    @Test func makesIDsWithoutVersionsOrAccents() {
        #expect(CatalogueBuilder.slug("Compás 1.3") == "compas")
        #expect(CatalogueBuilder.slug("Gnomad Synth V1") == "gnomad-synth")
        #expect(CatalogueBuilder.slug("SHRUB v1.39") == "shrub")
        #expect(CatalogueBuilder.slug("RAVE FM 2") == "rave-fm-2", "A number that's part of the name stays.")
        #expect(CatalogueBuilder.legacySlug("Compás 1.3") == "comp-s-1-3")
    }

    @Test func recordsEachListsOwnIDForAFirmwareTheyShare() {
        let editor = CatalogueEntry(
            id: "fm1-editor-compas",
            name: "Compás",
            links: [CatalogueLink(label: "Source", url: URL(string: "https://github.com/TexasRADIO/compas-firmware")!)],
            listing: .editor
        )
        let listed = ListedFirmware(
            name: "Compás 1.3",
            links: [CatalogueLink(label: "GitHub", url: URL(string: "https://github.com/TexasRADIO/compas-firmware")!)]
        )
        let merged = CatalogueBuilder.merge(resourceHub: [listed], into: [editor])
        #expect(merged.map(\.id) == ["fm1-editor-compas"])
        #expect(merged.first?.formerIDs == ["resource-hub-compas", "resource-hub-comp-s-1-3"])
    }

    @Test func keepsThePreviousListsIDsButNotOnesAnotherFirmwareNowHas() {
        var earlierA22 = CatalogueEntry(id: "a22", name: "A22", listing: .hub)
        earlierA22.formerIDs = ["fm1-editor-a22", "fm1-editor-opx-solo"]
        var a22 = CatalogueEntry(id: "fm1-editor-a22", name: "A22", listing: .editor)
        a22.formerIDs = ["mutant-cloud-a22"]
        let opxSolo = CatalogueEntry(id: "fm1-editor-opx-solo", name: "OPX Solo", listing: .editor)
        let kept = CatalogueBuilder.keepingFormerIDs(of: [earlierA22], in: [a22, opxSolo])
        #expect(kept[0].formerIDs == ["mutant-cloud-a22", "a22"])
        #expect(kept[1].formerIDs == nil)
    }

    @Test func seedsAnIDLostBeforeListsKeptThem() {
        var compas = CatalogueEntry(id: "fm1-editor-compas", name: "Compás", listing: .editor)
        compas.formerIDs = ["resource-hub-comp-s-1-3"]
        let seeded = CatalogueBuilder.seeding(
            [compas], with: ["resource-hub-comp-s-1-0": "resource-hub-comp-s-1-3", "gone": "elsewhere"])
        #expect(seeded.first?.formerIDs == ["resource-hub-comp-s-1-3", "resource-hub-comp-s-1-0"])
    }
}
