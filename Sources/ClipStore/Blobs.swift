import Foundation

/// Sealed files in one folder, named by a keyed hash. Used for large representations and for thumbnails.
struct Blobs {
    let folder: URL
    let vault: Vault
    let suffix: String

    init(folder: URL, vault: Vault, suffix: String = "") throws {
        self.folder = folder
        self.vault = vault
        self.suffix = suffix
        try Files.makeFolder(folder)
    }

    func url(_ name: String) -> URL { folder.appending(path: name + suffix) }

    func write(_ data: Data, name: String) throws {
        let url = url(name)
        // The name is a keyed hash of the content: a file already there holds the same bytes.
        if FileManager.default.fileExists(atPath: url.path) { return }
        try Files.write(try vault.seal(data), to: url)
    }

    func read(_ name: String) throws -> Data {
        try vault.open(Data(contentsOf: url(name)))
    }

    func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: url(name).path) }

    func remove(_ name: String) {
        try? FileManager.default.removeItem(at: url(name))
    }

    func removeAll() throws {
        try? FileManager.default.removeItem(at: folder)
        try Files.makeFolder(folder)
    }
}

/// Files only this user can read.
enum Files {
    static func makeFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    static func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
