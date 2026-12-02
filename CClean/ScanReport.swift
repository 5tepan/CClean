import Foundation

struct ScanReport: Sendable {
    struct Entry: Identifiable, Sendable {
        var id: String { name }
        let name: String
        let bytes: Int64
    }

    let entries: [Entry]
    let totalBytes: Int64
    let hasUnreadableItems: Bool
}

protocol FolderScanning: Sendable {
    func scan(_ folder: URL) async throws -> ScanReport
}
