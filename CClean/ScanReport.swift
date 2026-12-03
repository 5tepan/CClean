import Foundation

struct ScanReport: Sendable {
    struct Entry: Identifiable, Sendable {
        enum Category: Sendable {
            case folder, file, link, other, unknown

            var title: LocalizedStringResource {
                switch self {
                case .folder: "Folder"
                case .file: "File"
                case .link: "Link"
                case .other: "Special Item"
                case .unknown: "Unknown"
                }
            }

            var symbol: String {
                switch self {
                case .folder: "folder"
                case .file: "doc"
                case .link: "link"
                case .other, .unknown: "questionmark.square.dashed"
                }
            }
        }

        enum Status: Sendable {
            case counted
            case partial
            case skipped(SkipReason)

            var title: LocalizedStringResource {
                switch self {
                case .counted: "Counted"
                case .partial: "Partially Counted"
                case .skipped(let reason): reason.title
                }
            }
        }

        var id: URL { url }
        var name: String { url.lastPathComponent }
        let url: URL
        let category: Category
        let bytes: Int64?
        let status: Status
    }

    enum SkipReason: CaseIterable, Sendable {
        case accessDenied, unavailable, dataless, symbolicLink, otherVolume, unsupported

        var title: LocalizedStringResource {
            switch self {
            case .accessDenied: "Access Denied"
            case .unavailable: "Could Not Read"
            case .dataless: "Cloud Only"
            case .symbolicLink: "Symbolic Link"
            case .otherVolume: "Another Volume"
            case .unsupported: "Unsupported File Type"
            }
        }

        var explanation: LocalizedStringResource {
            switch self {
            case .accessDenied: "macOS did not allow access to this item."
            case .unavailable: "The scan could not read this item's metadata."
            case .dataless: "This item is stored in the cloud. The scan does not download files."
            case .symbolicLink: "The scan skips symbolic links and does not follow their targets."
            case .otherVolume: "The scan stays on the volume of the selected folder."
            case .unsupported: "The scan counts regular files and folders."
            }
        }

        var affectsCompleteness: Bool {
            switch self {
            case .accessDenied, .unavailable, .dataless: true
            case .symbolicLink, .otherVolume, .unsupported: false
            }
        }
    }

    struct SkippedItem: Sendable {
        let url: URL
        let reason: SkipReason
    }

    struct Progress: Sendable {
        var totalBytes: Int64 = 0
        var fileCount = 0
        var repeatedHardLinks = 0
        var skips: [SkipReason: Int] = [:]
        var currentItem: String?

        var skipCount: Int { skips.values.reduce(0, +) }
        var incompleteCount: Int {
            skips.reduce(0) { count, skip in
                count + (skip.key.affectsCompleteness ? skip.value : 0)
            }
        }
    }

    struct Batch: Sendable {
        let entries: [Entry]
        let progress: Progress
        let skippedItems: [SkippedItem]
    }

    struct Snapshot: Sendable {
        let totalBytes: Int64
        let fileCount: Int
        let date: Date
    }

    struct DuplicateReport: Sendable {
        struct Group: Sendable {
            let size: Int64
            let files: [URL]
        }

        let groups: [Group]
        let hardLinks: Int
        let cloudItems: Int
        let unreadableItems: Int
    }

    var entries: [Entry] = []
    var progress = Progress()
    var skippedItems: [SkippedItem] = []
}

enum FolderScanError: LocalizedError {
    case accessDenied
    case dataless
    case notDirectory
    case cannotPreventDownload
    case sizeOutOfRange

    var errorDescription: String? {
        switch self {
        case .accessDenied: String(localized: "macOS did not allow access to this folder.")
        case .dataless: String(localized: "This folder is stored in the cloud. The scan does not download folders.")
        case .notDirectory: String(localized: "Select a folder directly, without using a symbolic link.")
        case .cannotPreventDownload: String(localized: "Could not prevent automatic downloads from the cloud.")
        case .sizeOutOfRange: String(localized: "The total size is too large to calculate.")
        }
    }
}

protocol FolderScanning: Sendable {
    func scan(_ folder: URL) -> AsyncThrowingStream<ScanReport.Batch, any Error>
}
