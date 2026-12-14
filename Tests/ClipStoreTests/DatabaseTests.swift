@testable import ClipStore
import Foundation
import Testing

@Suite struct DatabaseTests {
    let temp = TempFolder()

    func open() throws -> Database {
        try FileManager.default.createDirectory(at: temp.url, withIntermediateDirectories: true)
        return try Database(path: temp.url.appending(path: "test.sqlite").path)
    }

    @Test func valuesRoundTrip() throws {
        let db = try open()
        try db.run("CREATE TABLE t (a, b, c, d, e)")
        let values: [Database.Value] = [.null, .int(-42), .double(1.5), .text("héllo"), .blob(Data([0, 1, 2]))]
        try db.query("INSERT INTO t VALUES (?, ?, ?, ?, ?)", values)
        #expect(try db.query("SELECT * FROM t") == [values])
        #expect(db.lastInsertID == 1)
    }

    @Test func emptyBlobIsNotNull() throws {
        let db = try open()
        try db.run("CREATE TABLE t (a)")
        try db.query("INSERT INTO t VALUES (?)", [.blob(Data())])
        #expect(try db.query("SELECT a IS NULL FROM t").first?.first == .int(0))
    }

    @Test func transactionRollsBack() throws {
        let db = try open()
        try db.run("CREATE TABLE t (a UNIQUE)")
        try db.query("INSERT INTO t VALUES (1)")
        #expect(throws: Database.Failure.self) {
            try db.transaction {
                try db.query("INSERT INTO t VALUES (2)")
                try db.query("INSERT INTO t VALUES (1)")
            }
        }
        #expect(try db.query("SELECT count(*) FROM t").first?.first == .int(1))
    }

    @Test func walMode() throws {
        #expect(try open().query("PRAGMA journal_mode").first?.first == .text("wal"))
    }
}
