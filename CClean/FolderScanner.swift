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

enum FolderScanner {
    static func scan(_ folder: URL) throws -> ScanReport {
        try Task.checkCancellation()

        let hasAccess = folder.startAccessingSecurityScopedResource()
        defer {
            if hasAccess { folder.stopAccessingSecurityScopedResource() }
        }

        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let root = try folder.resourceValues(forKeys: keys)
        guard root.isDirectory == true, root.isSymbolicLink == false else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }

        var hasUnreadableItems = false
        var rootError: Error?
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: Array(keys),
            options: [],
            errorHandler: { url, error in
                if url.standardizedFileURL.path == folder.standardizedFileURL.path {
                    rootError = error
                    return false
                }
                hasUnreadableItems = true
                return true
            }
        ) else {
            throw CocoaError(.fileReadUnknown)
        }

        var sizes: [String: Int64] = [:]
        var topLevelName = ""
        for case let url as URL in enumerator {
            try Task.checkCancellation()
            do {
                let values = try url.resourceValues(forKeys: keys)
                if values.isSymbolicLink == true {
                    enumerator.skipDescendants()
                    continue
                }

                if enumerator.level == 1 {
                    topLevelName = url.lastPathComponent
                    sizes[topLevelName] = 0
                }

                if values.isRegularFile == true, let size = values.fileSize {
                    sizes[topLevelName, default: 0] += Int64(size)
                } else if values.isRegularFile == true {
                    hasUnreadableItems = true
                }
            } catch {
                enumerator.skipDescendants()
                hasUnreadableItems = true
            }
        }

        try Task.checkCancellation()
        if let rootError { throw rootError }
        return ScanReport(
            entries: sizes.map { ScanReport.Entry(name: $0.key, bytes: $0.value) }.sorted {
                if $0.bytes == $1.bytes { return $0.name < $1.name }
                return $0.bytes > $1.bytes
            },
            totalBytes: sizes.values.reduce(0, +),
            hasUnreadableItems: hasUnreadableItems
        )
    }
}
