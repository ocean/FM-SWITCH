@_spi(Testing) import FM1Kit
import Foundation
import Testing

@testable import FMSwitch

/// Reading each firmware's package, to leave out firmwares for other devices.
struct PackageFactsTests {
    private static let fm1URL = URL(string: "https://github.com/bungle/fm1/releases/download/v1/fm1.fwsc")!
    private static let smkURL = URL(string: "https://github.com/bungle/smk/releases/download/v1/smk.fwsc")!
    private static let fm1Package = FwscPackage.sampleFile(product: "FM-1_916")
    /// FM1Kit refuses an SMK-37's identity, which has a space.
    private static let smkPackage = FwscPackage.sampleFile(product: "SMK-37 Elite_900")

    private static func entry(_ id: String, at url: URL) -> CatalogueEntry {
        CatalogueEntry(
            id: id, name: id, packageURL: url, packageOrigin: .githubRelease, listing: .mutantCloud)
    }

    @Test func readsWhatAPackageIsBuiltFor() throws {
        #expect(try PackageFacts(reading: Self.fm1Package, from: Self.fm1URL).product == "FM-1_916")
        let smk = try PackageFacts(reading: Self.smkPackage, from: Self.smkURL)
        #expect(smk.product == "SMK-37 Elite_900")
        #expect(smk.isForAnotherDevice)
        #expect(throws: (any Error).self) { try PackageFacts(reading: Data("<html>".utf8), from: Self.fm1URL) }
        #expect(PackageFacts(sha256: "", url: Self.smkURL, product: "Pocket AMP_194").isForAnotherDevice)
        #expect(!PackageFacts(sha256: "", url: Self.fm1URL, product: "FM-1_Q03").isForAnotherDevice)
    }

    @Test func leavesOutFirmwaresWhosePackageIsForAnotherDevice() async {
        let builder = CatalogueBuilder(fetch: { url in
            url == Self.smkURL ? Self.smkPackage : Self.fm1Package
        })
        let read = await builder.readingPackages(
            [Self.entry("compagnon", at: Self.smkURL), Self.entry("compagnon-fm1", at: Self.fm1URL)],
            previous: [:])
        #expect(read.map(\.id) == ["compagnon-fm1"])
        #expect(read.first?.packageFacts?.product == "FM-1_916")
    }

    @Test func readsEachPackageOnce() async {
        var earlier = Self.entry("compagnon-fm1", at: Self.fm1URL)
        earlier.packageFacts = PackageFacts(
            sha256: FwscPackage.sha256Hex(Self.fm1Package), url: Self.fm1URL, product: "FM-1_916")
        let builder = CatalogueBuilder(fetch: { url in
            Issue.record("Downloaded \(url) again.")
            throw URLError(.fileDoesNotExist)
        })
        var entry = Self.entry("compagnon-fm1", at: Self.fm1URL)
        entry.sha256 = FwscPackage.sha256Hex(Self.fm1Package)
        let read = await builder.readingPackages([entry], previous: ["compagnon-fm1": earlier])
        #expect(read.first?.packageFacts?.product == "FM-1_916")
    }

    @Test func neverDownloadsTheHubsOwnCopy() async {
        let builder = CatalogueBuilder(fetch: { url in
            Issue.record("Downloaded \(url).")
            throw URLError(.fileDoesNotExist)
        })
        var entry = Self.entry("tuna", at: URL(string: "https://thefirmwarehub.com/fw/tuna.fwsc")!)
        entry.packageOrigin = .hub
        #expect(await builder.readingPackages([entry], previous: [:]).first?.packageFacts == nil)
    }
}
