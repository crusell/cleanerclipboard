/// Which end of the stack the next paste comes from.
public enum StackOrder: String, Codable, CaseIterable, Sendable {
    /// A queue: the earliest copy is pasted first.
    case oldestFirst
    /// A stack: the latest copy is pasted first.
    case newestFirst

    public var label: String {
        switch self {
        case .oldestFirst: "Oldest first"
        case .newestFirst: "Newest first"
        }
    }

    /// The line under the order switch.
    public var explanation: String {
        switch self {
        case .oldestFirst: "Pastes in the order you copied. The first thing you copied comes out first."
        case .newestFirst: "Pastes in reverse. The last thing you copied comes out first."
        }
    }
}

/// Stack mode as a pure state machine: no clocks and no I/O. The app feeds it inputs and carries out its outputs.
/// The whole value is saved on every change, so a stack survives quitting.
///
/// The pasteboard always holds the next item. Entries are history item ids in copy order; the same id can
/// appear twice when the same thing is copied twice.
public struct StackMachine: Codable, Hashable, Sendable {
    public enum Input: Hashable, Sendable {
        case start
        case end
        /// A copy was recorded as this history item.
        case copied(Int64)
        /// A copy that was not recorded (private, from an ignored app, or while paused) took the pasteboard.
        /// The next ⌘V pastes it, so that paste does not consume the stack; the next item goes back after it.
        case unrecordedCopy
        /// A ⌘V was seen in another app (and it has had time to read the pasteboard).
        case pasteSeen
        /// An item was pasted from the history panel. Its ⌘V is ours and must be sent as this, not as `pasteSeen`.
        case historyPasted
        case setOrder(StackOrder)
        /// The item was deleted from the history: every entry of it goes.
        case remove(Int64)
        /// One row of the stack was removed.
        case removeEntry(at: Int)
        /// One row was dragged to another place: `to` is where it ends up.
        case moveEntry(from: Int, to: Int)
    }

    public enum Output: Hashable, Sendable {
        /// Put this history item on the pasteboard.
        case load(Int64)
        /// Items left to paste.
        case showCount(Int)
        case ended
    }

    public private(set) var isOn = false
    public private(set) var order: StackOrder
    public private(set) var entries: [Int64] = []
    public private(set) var lastPasted: Int64?
    /// The pasteboard holds an unrecorded copy rather than the next item.
    public private(set) var pasteboardIsForeign = false
    /// The setting "End the stack when it is empty".
    public var endsWhenEmpty: Bool

    public init(order: StackOrder = .oldestFirst, endsWhenEmpty: Bool = true) {
        self.order = order
        self.endsWhenEmpty = endsWhenEmpty
    }

    /// A machine as it was saved.
    public init(isOn: Bool, order: StackOrder, entries: [Int64], lastPasted: Int64?, pasteboardIsForeign: Bool, endsWhenEmpty: Bool) {
        self.isOn = isOn
        self.order = order
        self.entries = isOn ? entries : []
        self.lastPasted = isOn ? lastPasted : nil
        self.pasteboardIsForeign = isOn && pasteboardIsForeign
        self.endsWhenEmpty = endsWhenEmpty
    }

    /// The item the next ⌘V pastes.
    public var next: Int64? {
        order == .oldestFirst ? entries.first : entries.last
    }

    /// What the Stack tab says is left: "3 to paste", or nothing to paste when the stack is empty or off.
    public var countLabel: String {
        entries.isEmpty ? "Nothing to paste" : "\(entries.count) to paste"
    }

    /// When the entry at this index is pasted: 1 is next. Rows stay in copy order and show this.
    public func turn(ofEntryAt index: Int) -> Int? {
        guard entries.indices.contains(index) else { return nil }
        return order == .oldestFirst ? index + 1 : entries.count - index
    }

    /// At launch, for a stack that was on when the app quit: put the next item back on the pasteboard.
    /// That load replaces any unrecorded copy, so the next ⌘V consumes the item.
    public mutating func resume() -> [Output] {
        guard isOn else { return [] }
        guard let next else { return [.showCount(entries.count)] }
        pasteboardIsForeign = false
        return [.load(next), .showCount(entries.count)]
    }

    public mutating func handle(_ input: Input) -> [Output] {
        let outputs = step(input)
        // Any load puts the next item (or the kept one, at the end) back on the pasteboard.
        if outputs.contains(where: { if case .load = $0 { true } else { false } }) { pasteboardIsForeign = false }
        return outputs
    }

    private mutating func step(_ input: Input) -> [Output] {
        switch input {
        case .start:
            guard !isOn else { return [] }
            isOn = true
            entries = []
            lastPasted = nil
            pasteboardIsForeign = false
            return [.showCount(0)]

        case .end:
            guard isOn else { return [] }
            // The pasteboard is left with the last thing pasted, or else the latest copy.
            let keep = lastPasted ?? entries.last
            reset()
            return (keep.map { [.load($0)] } ?? []) + [.ended]

        case .copied(let id):
            guard isOn else { return [] }
            entries.append(id)
            // The copy itself is on the pasteboard, and it or the restored oldest is next.
            pasteboardIsForeign = false
            // The copy is on the pasteboard; when it is not next, the next one goes back.
            let restore: [Output] = order == .oldestFirst && entries.count > 1 ? [.load(entries[0])] : []
            return restore + [.showCount(entries.count)]

        case .unrecordedCopy:
            guard isOn else { return [] }
            pasteboardIsForeign = true
            return []

        case .pasteSeen:
            guard isOn, let pasted = next else { return [] }
            // The unrecorded copy was pasted, not the stack's next item.
            if pasteboardIsForeign { return [.load(pasted)] }
            if order == .oldestFirst { entries.removeFirst() } else { entries.removeLast() }
            lastPasted = pasted
            if let next { return [.load(next), .showCount(entries.count)] }
            // Empty: the pasteboard keeps what was just pasted, so ⌘V pastes it again.
            if endsWhenEmpty {
                reset()
                return [.ended]
            }
            return [.showCount(0)]

        case .historyPasted:
            // The history paste took the pasteboard; the stack is not consumed and its next item goes back.
            guard isOn, let next else { return [] }
            return [.load(next)]

        case .setOrder(let newOrder):
            guard newOrder != order else { return [] }
            order = newOrder
            guard isOn, let next else { return [] }
            return [.load(next)]

        case .remove(let id):
            if lastPasted == id { lastPasted = nil }
            return removing { $0.removeAll { $0 == id } }

        case .removeEntry(let index):
            guard entries.indices.contains(index) else { return [] }
            return removing { $0.remove(at: index) }

        case .moveEntry(let from, let to):
            guard isOn, from != to, entries.indices.contains(from), entries.indices.contains(to) else { return [] }
            let before = next
            entries.insert(entries.remove(at: from), at: to)
            // The pasteboard always holds the next item.
            return next != before ? next.map { [.load($0)] } ?? [] : []
        }
    }

    /// Removing rows never ends the stack; only pasting can empty it on its own.
    private mutating func removing(_ change: (inout [Int64]) -> Void) -> [Output] {
        let before = next
        let count = entries.count
        change(&entries)
        guard isOn, entries.count != count else { return [] }
        let reload: [Output] = next != before ? next.map { [.load($0)] } ?? [] : []
        return reload + [.showCount(entries.count)]
    }

    private mutating func reset() {
        isOn = false
        entries = []
        lastPasted = nil
        pasteboardIsForeign = false
    }
}
