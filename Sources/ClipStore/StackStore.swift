import ClipCore
import Foundation

/// Stack mode survives quitting: the machine is saved on every change and restored at launch.
extension Store {
    public func saveStack(_ machine: StackMachine) throws {
        try lock.withLock {
            try db.transaction {
                try db.query("""
                    INSERT OR REPLACE INTO stack (id, is_on, ord, last_pasted, foreign_copy, ends_when_empty)
                    VALUES (1, ?, ?, ?, ?, ?)
                    """, [.int(machine.isOn ? 1 : 0), .text(machine.order.rawValue), machine.lastPasted.map { .int($0) } ?? .null,
                          .int(machine.pasteboardIsForeign ? 1 : 0), .int(machine.endsWhenEmpty ? 1 : 0)])
                try db.run("DELETE FROM stack_item")
                for (position, id) in machine.entries.enumerated() {
                    try db.query("INSERT INTO stack_item (position, item_id) VALUES (?, ?)", [.int(Int64(position)), .int(id)])
                }
            }
        }
    }

    /// The saved machine, or nil when none was saved. Entries whose item has been deleted are gone.
    public func loadStack() throws -> StackMachine? {
        try lock.withLock {
            guard let row = try db.query("SELECT is_on, ord, last_pasted, foreign_copy, ends_when_empty FROM stack WHERE id = 1").first else { return nil }
            let entries = try db.query("SELECT item_id FROM stack_item ORDER BY position").compactMap { $0[0].int }
            return StackMachine(isOn: row[0].int == 1, order: StackOrder(rawValue: row[1].text ?? "") ?? .oldestFirst, entries: entries,
                                lastPasted: row[2].int, pasteboardIsForeign: row[3].int == 1, endsWhenEmpty: row[4].int == 1)
        }
    }
}
