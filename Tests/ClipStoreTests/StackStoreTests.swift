import ClipCore
@testable import ClipStore
import Foundation
import Testing

@Suite struct StackStoreTests {
    let temp = TempFolder()

    func open() throws -> Store { try Store.open(folder: temp.store, keys: MemoryKeyStore(key: fixedKey)) }

    @Test func nothingSavedYet() throws {
        #expect(try open().loadStack() == nil)
    }

    /// Quit with a stack on: the same machine comes back, and the next item goes back on the pasteboard.
    @Test func survivesQuitting() throws {
        let store = try open()
        let ids = try (1...4).map { try #require(added(try store.insert(text("item \($0)")))).id }
        var machine = StackMachine(order: .newestFirst, endsWhenEmpty: false)
        _ = machine.handle(.start)
        for id in ids { _ = machine.handle(.copied(id)) }
        _ = machine.handle(.copied(ids[0]))  // the same thing copied twice is two entries
        _ = machine.handle(.pasteSeen)
        _ = machine.handle(.unrecordedCopy)
        try store.saveStack(machine)

        var restored = try #require(try open().loadStack())
        #expect(restored == machine)
        #expect(restored.resume() == [.load(ids[3]), .showCount(4)])
    }

    @Test func savedOnEveryChange() throws {
        let store = try open()
        let id = try #require(added(try store.insert(text("one")))).id
        var machine = StackMachine()
        _ = machine.handle(.start)
        _ = machine.handle(.copied(id))
        try store.saveStack(machine)
        _ = machine.handle(.end)
        try store.saveStack(machine)
        let loaded = try #require(try store.loadStack())
        #expect(!loaded.isOn && loaded.entries.isEmpty)
    }

    @Test func deletedItemsLeaveTheStack() throws {
        let store = try open()
        let a = try #require(added(try store.insert(text("a")))).id
        let b = try #require(added(try store.insert(text("b")))).id
        var machine = StackMachine()
        _ = machine.handle(.start)
        _ = machine.handle(.copied(a))
        _ = machine.handle(.copied(b))
        try store.saveStack(machine)
        try store.delete([a])
        #expect(try store.loadStack()?.entries == [b])
    }

    /// Five copies in Oldest first, two pasted, then quit: after relaunch the third is put back on the pasteboard.
    @Test func quitWithThreeLeft() throws {
        let store = try open()
        let ids = try (1...5).map { try #require(added(try store.insert(text("line \($0)")))).id }
        var machine = StackMachine()
        _ = machine.handle(.start)
        for id in ids { _ = machine.handle(.copied(id)) }
        _ = machine.handle(.pasteSeen)
        _ = machine.handle(.pasteSeen)
        try store.saveStack(machine)

        var restored = try #require(try open().loadStack())
        #expect(restored.resume() == [.load(ids[2]), .showCount(3)])
        #expect(restored.handle(.pasteSeen) == [.load(ids[3]), .showCount(2)])
    }
}
