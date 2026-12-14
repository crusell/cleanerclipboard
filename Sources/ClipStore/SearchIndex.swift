import ClipCore
import Foundation
import Synchronization

/// Decrypted titles and the start of each text, in memory only: an index on disk would hold content in the clear.
/// Built off the main thread after launch; until then `isReady` is false and the list shows recent rows.
public final class SearchIndex: Sendable {
    private struct State {
        var entries: [Ranker.Entry] = []
        var isReady = false
        /// Goes up with every clear, so a build read before it is not put back.
        var generation = 0
    }

    private let state = Mutex(State())

    public init() {}

    public var isReady: Bool { state.withLock { $0.isReady } }
    public var count: Int { state.withLock { $0.entries.count } }
    /// Read before `Store.searchEntries` and passed to `build`.
    public var generation: Int { state.withLock { $0.generation } }

    /// Replaces the whole index, from `Store.searchEntries`. Ignored when the index was cleared since `generation` was read.
    public func build(_ entries: [Ranker.Entry], generation: Int? = nil) {
        state.withLock {
            if let generation, generation != $0.generation {
                $0.isReady = true
                return
            }
            // Inserts that arrived while building are kept.
            let built = Set(entries.map(\.id))
            $0.entries = entries + $0.entries.filter { !built.contains($0.id) }
            $0.isReady = true
        }
    }

    /// Adds an entry or replaces the one with its id (after a pin or a move to the top).
    public func upsert(_ entry: Ranker.Entry) {
        state.withLock { s in
            if let i = s.entries.firstIndex(where: { $0.id == entry.id }) { s.entries[i] = entry } else { s.entries.append(entry) }
        }
    }

    public func remove(_ ids: Set<Int64>) {
        guard !ids.isEmpty else { return }
        state.withLock { $0.entries.removeAll { ids.contains($0.id) } }
    }

    /// Clear history wipes it.
    public func clear() {
        state.withLock {
            $0.entries = []
            $0.generation += 1
        }
    }

    public func search(_ query: String, filter: Filter = .all) -> [Int64] {
        let entries = state.withLock { $0.entries }
        return Ranker.rank(entries, query: query, filter: filter)
    }
}
