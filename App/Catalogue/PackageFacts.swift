import FM1Kit
import Foundation
import os

/// What a firmware's package says about itself, read with FM1Kit when fm1-catalogue builds the
/// list.
///
/// The lists' own words can be wrong (anyone can edit mutant.cloud), so the package is the one
/// to trust for what it's built for. Each package is read once: a later list keeps what was read
/// while the package stays the same.
struct PackageFacts: Codable, Sendable, Hashable {
    /// The package read: its checksum, and where it was downloaded from.
    var sha256: String
    var url: URL
    /// The device and version the package is built for, as FM1Kit reads it, e.g. "FM-1_015" or
    /// "SMK-37 Elite_101".
    var product: String

    init(sha256: String, url: URL, product: String) {
        self.sha256 = sha256.lowercased()
        self.url = url
        self.product = product
    }

    /// Reads a downloaded package, throwing when it isn't one.
    ///
    /// FM1Kit refuses another device's package, but says what it names, as in "SMK-37 Elite_900"
    /// or "Pocket AMP_194".
    init(reading data: Data, from url: URL) throws {
        self.init(sha256: FwscPackage.sha256Hex(data), url: url, product: try Self.product(of: data))
    }

    /// The identity a package names, even one FM1Kit refuses as another device's.
    private static func product(of data: Data) throws -> String {
        do {
            return try FwscPackage(data: data).product
        } catch FwscPackage.Failure.unreadableProduct(let named) where model(of: named) != nil {
            return named
        } catch FwscPackage.Failure.unexpectedModel(let named) {
            return named
        }
    }

    /// Whether these facts are for the entry's package: the same checksum when the list gives
    /// one, otherwise the same address.
    func describe(_ entry: CatalogueEntry) -> Bool {
        if let sha256 = entry.sha256 { return sha256.lowercased() == self.sha256 }
        return entry.packageURL == url
    }

    /// Whether the package is built for another device, such as the SMK-37 or the Pocket AMP.
    var isForAnotherDevice: Bool {
        guard let model = Self.model(of: product) else { return false }
        return model.lowercased().replacing(/[^a-z0-9]/, with: "") != "fm1"
    }

    /// The device a package's identity names, as "SMK-37 Elite" in "SMK-37 Elite_900", or nil
    /// when it doesn't read as one.
    static func model(of product: String) -> String? {
        product.wholeMatch(of: /([A-Za-z][A-Za-z0-9 -]{0,23})_[A-Za-z0-9]{1,12}/).map { String($0.output.1) }
    }
}

extension CatalogueBuilder {
    /// `entries` with what each package says about itself, without the firmwares whose packages
    /// are for another device.
    ///
    /// A package is downloaded only when neither the entry nor `previous` has read it already.
    /// The Firmware Hub's own copies are never downloaded, as its terms ask.
    func readingPackages(_ entries: [CatalogueEntry], previous: [String: CatalogueEntry]) async
        -> [CatalogueEntry]
    {
        var read = entries
        for start in stride(from: 0, to: entries.count, by: Self.packagesReadAtOnce) {
            let batch = start..<min(start + Self.packagesReadAtOnce, entries.count)
            await withTaskGroup(of: (Int, PackageFacts?).self) { group in
                for index in batch {
                    group.addTask { (index, await facts(for: entries[index], previous: previous[entries[index].id])) }
                }
                for await (index, facts) in group {
                    read[index].packageFacts = facts
                }
            }
        }
        return read.filter { $0.packageFacts?.isForAnotherDevice != true }
    }

    private static let packageLog = Logger(subsystem: "dev.drewr.fmswitch", category: "package-facts")

    /// How many packages are downloaded at once.
    static let packagesReadAtOnce = 8

    private func facts(for entry: CatalogueEntry, previous: CatalogueEntry?) async -> PackageFacts? {
        guard let url = entry.packageURL, entry.isDownloadable else { return nil }
        if let known = entry.packageFacts, known.describe(entry) { return known }
        if let known = previous?.packageFacts, known.describe(entry) { return known }
        do {
            return try PackageFacts(reading: await fetch(url), from: url)
        } catch {
            // Left unread rather than failing the list: the next build tries again.
            Self.packageLog.error(
                "Couldn't read \(entry.name, privacy: .public)'s package at \(url, privacy: .public): \(error)")
            return nil
        }
    }
}
