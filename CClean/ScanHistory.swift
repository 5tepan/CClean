import CryptoKit
import Darwin
import Foundation

struct ScanHistory {
    struct Record: Codable, Identifiable {
        let id: UUID
        let folderKey: String
        let folderName: String
        let snapshot: ScanReport.Snapshot

        init(folder: URL, snapshot: ScanReport.Snapshot) {
            id = UUID()
            folderKey = ScanHistory.key(for: folder)
            folderName = folder.lastPathComponent.isEmpty ? "/" : folder.lastPathComponent
            self.snapshot = snapshot
        }
    }

    struct Contents: Codable {
        var enabled = false
        var records: [Record] = []
    }

    static let limit = 25
    static var local: ScanHistory {
        .init(file: URL.applicationSupportDirectory.appending(path: "DirPrism/ScanHistory.json"))
    }

    let file: URL

    static func key(for folder: URL) -> String {
        let path = folder.standardizedFileURL.path(percentEncoded: false)
        return Data(SHA256.hash(data: Data(path.utf8))).base64EncodedString()
    }

    func load() throws -> Contents {
        let fd = file.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK) } ?? -1
        }
        if fd < 0 && errno == ENOENT { return Contents() }
        guard fd >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        let limit = 65_536
        var attributes = stat()
        guard fstat(fd, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG,
            attributes.st_uid == geteuid(), attributes.st_nlink == 1, attributes.st_size <= limit
        else { throw CocoaError(.fileReadCorruptFile) }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw CocoaError(.fileReadCorruptFile) }
        let history = try JSONDecoder().decode(Contents.self, from: data)
        guard history.records.count <= Self.limit,
            history.records.allSatisfy({ $0.snapshot.totalBytes >= 0 && $0.snapshot.fileCount >= 0 })
        else { throw CocoaError(.fileReadCorruptFile) }
        return history
    }

    func update(
        resettingInvalidContents: Bool = false,
        _ change: (inout Contents) -> Void
    ) throws -> Contents {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let lockFile = directory.appending(path: "ScanHistory.lock")
        let fd = lockFile.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK, 0o600) } ?? -1
        }
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        defer { close(fd) }
        var attributes = stat()
        guard fstat(fd, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG,
            attributes.st_uid == geteuid(), attributes.st_nlink == 1, flock(fd, LOCK_EX | LOCK_NB) == 0
        else { throw CocoaError(.fileWriteUnknown) }

        var history: Contents
        do {
            history = try load()
        } catch  where resettingInvalidContents {
            history = Contents()
        }
        change(&history)
        try save(history)
        return history
    }

    private func save(_ history: Contents) throws {
        if !history.enabled && history.records.isEmpty {
            do {
                try FileManager.default.removeItem(at: file)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                return
            }
        } else {
            let data = try JSONEncoder().encode(history)
            try data.write(to: file, options: .atomic)
        }
    }
}
