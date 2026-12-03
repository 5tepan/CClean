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

    struct Snapshot: Codable, Sendable {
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

struct AppDataReview: Sendable {
    enum Location: String, CaseIterable, Sendable {
        case caches = "Caches"
        case preferences = "Preferences"
        case savedState = "Saved Application State"
        case containers = "Containers"
        case groupContainers = "Group Containers"
        case support = "Application Support"

        var title: LocalizedStringResource {
            switch self {
            case .caches: "Application Cache"
            case .preferences: "Preferences"
            case .savedState: "Saved Window State"
            case .containers: "App Sandbox Container"
            case .groupContainers: "Shared Container"
            case .support: "Application Support"
            }
        }

        var clue: LocalizedStringResource {
            switch self {
            case .caches, .preferences, .savedState, .containers:
                "The full app identifier matches an entry in the standard location for this data."
            case .groupContainers:
                "The name matches. Other apps may share this folder."
            case .support:
                "Only the folder name matches. The owner of its contents is unknown."
            }
        }

        func names(for identifier: String) -> [String] {
            switch self {
            case .preferences: ["\(identifier).plist"]
            case .savedState: ["\(identifier).savedState"]
            case .groupContainers: [identifier, "group.\(identifier)"]
            default: [identifier]
            }
        }
    }

    struct Item: Identifiable, Sendable {
        var id: URL { url }
        let url: URL
        let location: Location
    }

    let items: [Item]
    let inaccessibleLocations: [Location]

    static func identifier(from text: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let bytes = value.utf8
        guard bytes.count <= 200,
            bytes.allSatisfy({ byte in
                (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
                    || byte == 45 || byte == 46
            })
        else { return nil }
        let segments = value.split(separator: ".", omittingEmptySubsequences: false)
        guard segments.count > 1, segments.allSatisfy({ !$0.isEmpty }) else { return nil }
        return value
    }

    static func locations(in folder: URL, home: URL?) -> [Location] {
        guard let home, folder.isFileURL, folder.host()?.isEmpty != false else { return [] }
        let library = home.appending(path: "Library").standardizedFileURL
        let selected = folder.standardizedFileURL
        if selected.path == library.path { return Location.allCases }
        guard selected.deletingLastPathComponent().path == library.path,
            let match = Location(rawValue: selected.lastPathComponent)
        else { return [] }
        return [match]
    }
}
