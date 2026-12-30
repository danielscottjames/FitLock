import Foundation

enum StableOrder {
    /// Tokens are opaque; their canonical encodings provide a persistent order
    /// without exposing or guessing app names. Never sort by randomized hashValue.
    static func sorted<T: Encodable & Hashable>(_ values: Set<T>) throws -> [T] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try values.map { (value: $0, key: try encoder.encode($0)) }
            .sorted { $0.key.lexicographicallyPrecedes($1.key) }.map(\.value)
    }
}
