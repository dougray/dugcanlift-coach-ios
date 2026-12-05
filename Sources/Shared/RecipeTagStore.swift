import Foundation
import LiftCore

/// A recipe's tags, kept beside the recipe rather than on it.
///
/// `Recipe` is LiftKit's shared `@Model`, so a `tags` property there would be a
/// schema change for LIFT iPhone too. This is the side-car instead, the shape
/// `RoadPicks` and `cookPlanOwners` already have: one JSON object under
/// `recipeTags` in `UserDefaults`, `{recipe uuidString: [tag]}`. A recipe with
/// no tags has **no key at all**, never `[]`.
///
/// The rules -- trimmed, blank dropped, first-typed case kept, one tag per
/// spelling ignoring case, order as entered -- are the kit's `RecipeTags`,
/// shared by all six Cook builds; every write goes through `normalize`, and a
/// junk side-car reads as no tags, never a failed launch.
///
/// **Tags never reach a number.** Nothing here is read by `PlanLinkEncoder`,
/// a total, an amount or the shopping list. Deleting a recipe sweeps its entry
/// (`CookView.delete`); a backup carries them as `tags` on each recipe
/// (`BackupCodec`, `WebLibraryImporter`).
struct RecipeTagStore {
    static let storageKey = "recipeTags"

    /// What the editor's tag field accepts, in characters: the kit's number.
    /// The rule itself never cuts, so a longer tag from a backup is kept whole.
    static let editorLimit = RecipeTags.editorMaxLength

    // Words (approved 2026-11-30; every build says the same).
    static let tagsTitle = String(localized: "Tags")
    static let addTagTitle = String(localized: "Add tag")
    static let allTitle = String(localized: "All")

    let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// Every recipe's tags, keyed by id. Junk reads as none.
    func all() -> [UUID: [String]] {
        Self.decode(defaults.data(forKey: Self.storageKey))
    }

    func tags(for id: UUID) -> [String] {
        all()[id] ?? []
    }

    /// Replaces one recipe's tags. An empty list removes the key.
    func set(_ tags: [String], for id: UUID) {
        var map = all()
        let cleaned = RecipeTags.normalize(tags)
        if cleaned.isEmpty {
            guard map.removeValue(forKey: id) != nil else { return }
        } else {
            map[id] = cleaned
        }
        write(map)
    }

    /// Drops a deleted recipe's tags. Writes nothing when it had none.
    func remove(_ id: UUID) {
        var map = all()
        guard map.removeValue(forKey: id) != nil else { return }
        write(map)
    }

    /// A restore's rule for one recipe: the device's tags first, then the
    /// file's not already there ignoring case. Nothing is ever removed.
    func union(_ incoming: [String], into id: UUID) {
        let current = tags(for: id)
        let merged = RecipeTags.union(local: current, incoming: RecipeTags.normalize(incoming))
        guard merged != current else { return }
        set(merged, for: id)
    }

    private func write(_ map: [UUID: [String]]) {
        if map.isEmpty {
            defaults.removeObject(forKey: Self.storageKey)
            return
        }
        let keyed = Dictionary(uniqueKeysWithValues: map.map { ($0.key.uuidString, $0.value) })
        guard let data = try? JSONSerialization.data(withJSONObject: keyed, options: [.sortedKeys]) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    /// The side-car read leniently: an entry whose key is not a UUID, or whose
    /// value is not a list, is no tags for nobody; non-strings are dropped and
    /// the rest go through the kit's rule.
    static func decode(_ data: Data?) -> [UUID: [String]] {
        guard let data,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        var map: [UUID: [String]] = [:]
        for (key, value) in object {
            guard let id = UUID(uuidString: key) else { continue }
            let tags = RecipeTags.lenient(value)
            if !tags.isEmpty { map[id] = tags }
        }
        return map
    }
}

extension RecipeTagStore {
    /// `tags` on a recipe in a backup file (Coach's own and Coach web's):
    /// an array of strings, omitted when empty.
    ///
    /// **Read leniently**, as every build reads it: a value that is not an
    /// array is no tags, a non-string element is dropped, and the rest go
    /// through the kit's rule. A recipe is never refused over its tags.
    struct FileTags: Codable, Equatable {
        var values: [String]

        init(_ values: [String]) { self.values = values }

        init(from decoder: Decoder) throws {
            guard var list = try? decoder.unkeyedContainer() else { values = []; return }
            var kept: [String] = []
            while !list.isAtEnd {
                if let text = try? list.decode(String.self) {
                    kept.append(text)
                } else if (try? list.decode(Skipped.self)) == nil {
                    break
                }
            }
            values = RecipeTags.normalize(kept)
        }

        func encode(to encoder: Encoder) throws {
            var single = encoder.singleValueContainer()
            try single.encode(values)
        }

        /// Any element at all, decoded only to step past it.
        private struct Skipped: Decodable {
            init(from decoder: Decoder) throws {}
        }

        /// What a writer puts in the file: nil when there are none, so the
        /// key is left out rather than written as `[]`.
        static func written(_ tags: [String]) -> FileTags? {
            tags.isEmpty ? nil : FileTags(tags)
        }
    }
}
