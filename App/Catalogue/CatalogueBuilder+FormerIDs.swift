/// Keeping each firmware's other IDs from one list to the next, so what the app keeps under an
/// ID can follow a firmware when its ID changes.
///
/// A firmware's ID comes from the list that ranks first among those naming it (The Firmware Hub,
/// then fm1-editor.com, aroum's FM1 Resource Hub and mutant.cloud), so it changes when a list
/// ranked higher adds it. Each list's own ID for it is recorded as it's merged; this keeps the
/// ones from earlier lists too.
extension CatalogueBuilder {
    /// `entries`, each with the IDs `previous` had for it, and none another firmware now has as its
    /// own or that an earlier one claims.
    static func keepingFormerIDs(of previous: [CatalogueEntry], in entries: [CatalogueEntry]) -> [CatalogueEntry] {
        var entries = entries
        var indexByID: [String: Int] = [:]
        for (index, entry) in entries.enumerated() {
            for id in entry.formerIDs ?? [] where indexByID[id] == nil {
                indexByID[id] = index
            }
        }
        // A firmware's own ID points at it, whoever else once had it.
        for (index, entry) in entries.enumerated() {
            indexByID[entry.id] = index
        }
        for earlier in previous {
            let ids = [earlier.id] + (earlier.formerIDs ?? [])
            guard let index = ids.lazy.compactMap({ indexByID[$0] }).first else { continue }
            for id in ids {
                entries[index].addFormerID(id)
            }
        }
        let ownIDs = Set(entries.map(\.id))
        var claimed: Set<String> = []
        for index in entries.indices {
            let kept = (entries[index].formerIDs ?? []).filter { id in
                !ownIDs.contains(id) && claimed.insert(id).inserted
            }
            entries[index].formerIDs = kept.isEmpty ? nil : kept
        }
        return entries
    }

    /// `previous` with the IDs in `seed` (an old ID for each current one) added to the firmwares
    /// that have those current IDs, for IDs lost before lists kept them.
    static func seeding(_ previous: [CatalogueEntry], with seed: [String: String]) -> [CatalogueEntry] {
        var previous = previous
        for (old, current) in seed.sorted(by: { $0.key < $1.key }) {
            guard
                let index = previous.firstIndex(where: { entry in
                    entry.id == current || entry.formerIDs?.contains(current) == true
                })
            else { continue }
            previous[index].addFormerID(old)
        }
        return previous
    }
}

extension MergedCatalogue {
    /// Adds the IDs in `seed` (an old ID for each current one) to the firmwares that have those
    /// current IDs, for IDs lost before lists kept them.
    public mutating func addFormerIDs(_ seed: [String: String]) {
        entries = CatalogueBuilder.seeding(entries, with: seed)
    }
}
