import ClipCore
import Foundation
import Testing

@Suite struct StackMachineTests {
    /// A stack that has been started and has had these copies.
    func stack(_ order: StackOrder = .oldestFirst, copies: [Int64] = [], endsWhenEmpty: Bool = true) -> StackMachine {
        var m = StackMachine(order: order, endsWhenEmpty: endsWhenEmpty)
        _ = m.handle(.start)
        for id in copies { _ = m.handle(.copied(id)) }
        return m
    }

    @Test func startShowsAnEmptyCount() {
        var m = StackMachine()
        #expect(m.handle(.start) == [.showCount(0)])
        #expect(m.isOn && m.entries.isEmpty)
        #expect(m.handle(.start) == [])
    }

    @Test func offIgnoresCopiesAndPastes() {
        var m = StackMachine()
        #expect(m.handle(.copied(1)) == [])
        #expect(m.handle(.pasteSeen) == [])
        #expect(m.handle(.historyPasted) == [])
        #expect(m.handle(.end) == [])
        #expect(m.entries.isEmpty)
    }

    @Test func oldestFirstPastesInCopyOrder() {
        var m = stack(copies: [1, 2, 3])
        #expect(m.handle(.pasteSeen) == [.load(2), .showCount(2)])
        #expect(m.handle(.pasteSeen) == [.load(3), .showCount(1)])
        #expect(m.handle(.pasteSeen) == [.ended])
        #expect(!m.isOn)
    }

    @Test func newestFirstPastesLatestFirst() {
        var m = stack(.newestFirst, copies: [1, 2, 3])
        #expect(m.handle(.pasteSeen) == [.load(2), .showCount(2)])
        #expect(m.handle(.pasteSeen) == [.load(1), .showCount(1)])
        #expect(m.handle(.pasteSeen) == [.ended])
        #expect(m.lastPasted == nil)
    }

    /// The copy lands on the pasteboard; in Oldest first the oldest goes straight back.
    @Test func copyWhileOldestFirstPutsTheOldestBack() {
        var m = stack()
        #expect(m.handle(.copied(1)) == [.showCount(1)])
        #expect(m.handle(.copied(2)) == [.load(1), .showCount(2)])
        var n = stack(.newestFirst)
        _ = n.handle(.copied(1))
        #expect(n.handle(.copied(2)) == [.showCount(2)])
    }

    @Test func switchingOrderOnlyChangesWhichEnd() {
        var m = stack(copies: [1, 2, 3])
        _ = m.handle(.pasteSeen)
        #expect(m.handle(.setOrder(.newestFirst)) == [.load(3)])
        #expect(m.entries == [2, 3])
        #expect(m.handle(.setOrder(.newestFirst)) == [])
        #expect(m.handle(.pasteSeen) == [.load(2), .showCount(1)])
    }

    @Test func orderCanBeSetWhileOff() {
        var m = StackMachine()
        #expect(m.handle(.setOrder(.newestFirst)) == [])
        #expect(m.order == .newestFirst)
    }

    @Test func turnsFollowTheOrder() {
        var m = stack(copies: [1, 2, 3])
        #expect((0..<3).map { m.turn(ofEntryAt: $0) } == [1, 2, 3])
        _ = m.handle(.setOrder(.newestFirst))
        #expect((0..<3).map { m.turn(ofEntryAt: $0) } == [3, 2, 1])
        #expect(m.turn(ofEntryAt: 3) == nil)
    }

    /// Edit menu or context menu pastes are not seen: the same item stays next until a ⌘V is seen.
    @Test func unseenPasteRepeatsTheSameItem() {
        let m = stack(copies: [1, 2])
        #expect(m.next == 1)
        #expect(m.entries == [1, 2])
    }

    /// Secure input hides ⌘V from the tap, so no `pasteSeen` arrives and nothing advances.
    @Test func secureInputDoesNotAdvance() {
        var m = stack(copies: [1, 2])
        // Pastes happen in a secure field; no input reaches the machine. The next seen ⌘V still takes 1.
        #expect(m.next == 1)
        #expect(m.handle(.pasteSeen) == [.load(2), .showCount(1)])
        #expect(m.lastPasted == 1)
    }

    /// A private copy, a copy from an ignored app or one made while paused is pasted once, then the stack carries on.
    @Test func unrecordedCopyIsPastedWithoutConsumingTheStack() {
        var m = stack(copies: [1, 2])
        #expect(m.handle(.unrecordedCopy) == [])
        #expect(m.handle(.pasteSeen) == [.load(1)])
        #expect(m.entries == [1, 2] && m.lastPasted == nil)
        #expect(m.handle(.pasteSeen) == [.load(2), .showCount(1)])
    }

    @Test func recordedCopyAfterAnUnrecordedOneRestoresTheStack() {
        var m = stack(.newestFirst, copies: [1])
        _ = m.handle(.unrecordedCopy)
        #expect(m.handle(.copied(2)) == [.showCount(2)])
        #expect(m.handle(.pasteSeen) == [.load(1), .showCount(1)])
    }

    @Test func unrecordedCopyIsIgnoredWhileOff() {
        var m = StackMachine()
        #expect(m.handle(.unrecordedCopy) == [])
        #expect(!m.pasteboardIsForeign)
    }

    @Test func historyPasteDoesNotConsumeTheStack() {
        var m = stack(.newestFirst, copies: [1, 2])
        #expect(m.handle(.historyPasted) == [.load(2)])
        #expect(m.entries == [1, 2])
        var empty = stack()
        #expect(empty.handle(.historyPasted) == [])
    }

    @Test func sameThingCopiedTwiceIsTwoEntries() {
        var m = stack(copies: [7, 7])
        #expect(m.entries == [7, 7])
        #expect(m.handle(.pasteSeen) == [.load(7), .showCount(1)])
    }

    @Test func deletedFromHistoryLeavesTheStack() {
        var m = stack(copies: [1, 2, 1, 3])
        #expect(m.handle(.remove(1)) == [.load(2), .showCount(2)])
        #expect(m.entries == [2, 3])
        // Not next: nothing to load.
        #expect(m.handle(.remove(3)) == [.showCount(1)])
        #expect(m.handle(.remove(9)) == [])
    }

    @Test func removingARow() {
        var m = stack(copies: [1, 2, 3])
        #expect(m.handle(.removeEntry(at: 1)) == [.showCount(2)])
        #expect(m.handle(.removeEntry(at: 0)) == [.load(3), .showCount(1)])
        #expect(m.handle(.removeEntry(at: 5)) == [])
        // Removing the last row does not end the stack.
        #expect(m.handle(.removeEntry(at: 0)) == [.showCount(0)])
        #expect(m.isOn)
    }

    @Test func removingADuplicateOfTheNextLoadsNothing() {
        var m = stack(copies: [4, 4])
        #expect(m.handle(.removeEntry(at: 0)) == [.showCount(1)])
    }

    /// With the setting off, an empty stack stays on and ⌘V pastes the last item again.
    @Test func emptyStackWaitsWhenSettingIsOff() {
        var m = stack(copies: [1], endsWhenEmpty: false)
        #expect(m.handle(.pasteSeen) == [.showCount(0)])
        #expect(m.isOn && m.lastPasted == 1)
        #expect(m.handle(.pasteSeen) == [])
        #expect(m.handle(.copied(2)) == [.showCount(1)])
    }

    @Test func endLeavesTheLastPastedOnThePasteboard() {
        var m = stack(copies: [1, 2, 3])
        _ = m.handle(.pasteSeen)
        #expect(m.handle(.end) == [.load(1), .ended])
        #expect(!m.isOn && m.entries.isEmpty)
    }

    @Test func endWithNothingPastedLeavesTheLatestCopy() {
        var m = stack(copies: [1, 2])
        #expect(m.handle(.end) == [.load(2), .ended])
        var empty = stack()
        #expect(empty.handle(.end) == [.ended])
    }

    @Test func restartBeginsEmpty() {
        var m = stack(copies: [1, 2])
        _ = m.handle(.end)
        _ = m.handle(.start)
        #expect(m.entries.isEmpty && m.lastPasted == nil)
    }

    /// Quit or crash with a stack on: the saved state comes back and the next item is loaded again.
    @Test func survivesQuitting() throws {
        var m = stack(.newestFirst, copies: [1, 2, 3])
        _ = m.handle(.pasteSeen)
        let saved = try JSONEncoder().encode(m)
        var restored = try JSONDecoder().decode(StackMachine.self, from: saved)
        #expect(restored == m)
        #expect(restored.resume() == [.load(2), .showCount(2)])
        var empty = stack()
        #expect(empty.resume() == [.showCount(0)])
        var off = StackMachine()
        #expect(off.resume() == [])
    }

    /// Saved while the pasteboard held an unrecorded copy: resuming puts the next item back, so the first ⌘V
    /// after relaunch consumes it and the second pastes the one after.
    @Test func resumeClearsAForeignPasteboard() throws {
        var m = stack(.oldestFirst, copies: [1, 2, 3])
        _ = m.handle(.unrecordedCopy)
        #expect(m.pasteboardIsForeign)
        let saved = try JSONEncoder().encode(m)
        var restored = try JSONDecoder().decode(StackMachine.self, from: saved)
        #expect(restored.pasteboardIsForeign)
        #expect(restored.resume() == [.load(1), .showCount(3)])
        #expect(!restored.pasteboardIsForeign)
        #expect(restored.handle(.pasteSeen) == [.load(2), .showCount(2)])
        #expect(restored.handle(.pasteSeen) == [.load(3), .showCount(1)])
    }

    @Test func restoringInitGivesTheSameMachine() {
        var m = stack(.newestFirst, copies: [1, 2, 3], endsWhenEmpty: false)
        _ = m.handle(.pasteSeen)
        _ = m.handle(.unrecordedCopy)
        let restored = StackMachine(isOn: m.isOn, order: m.order, entries: m.entries, lastPasted: m.lastPasted,
                                    pasteboardIsForeign: m.pasteboardIsForeign, endsWhenEmpty: m.endsWhenEmpty)
        #expect(restored == m)
    }

    @Test func restoringAMachineThatIsOffKeepsNoEntries() {
        let m = StackMachine(isOn: false, order: .oldestFirst, entries: [1], lastPasted: 1, pasteboardIsForeign: true, endsWhenEmpty: true)
        #expect(m == StackMachine())
    }

    @Test func countLabelSaysWhatIsLeft() {
        #expect(StackMachine().countLabel == "Nothing to paste")
        #expect(stack(copies: [1, 2, 3]).countLabel == "3 to paste")
    }

    /// Five copies, two pasted in each order, then the order switched: the next paste comes from the other end.
    @Test func orderSwitchedHalfway() {
        var m = stack(copies: [1, 2, 3, 4, 5])
        #expect(m.handle(.pasteSeen) == [.load(2), .showCount(4)])
        #expect(m.handle(.pasteSeen) == [.load(3), .showCount(3)])
        #expect(m.handle(.setOrder(.newestFirst)) == [.load(5)])
        #expect(m.handle(.pasteSeen) == [.load(4), .showCount(2)])
        #expect(m.handle(.pasteSeen) == [.load(3), .showCount(1)])
        #expect(m.handle(.pasteSeen) == [.ended])
    }
}
