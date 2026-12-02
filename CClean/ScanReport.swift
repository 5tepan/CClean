import Foundation

struct ScanReport: Sendable {
    struct Entry: Identifiable, Sendable {
        enum Category: String, Sendable {
            case folder = "Папка"
            case file = "Файл"
            case link = "Ссылка"
            case other = "Другой тип"
            case unknown = "Не определено"
        }

        enum Status: Sendable {
            case counted
            case partial
            case skipped(SkipReason)

            var title: String {
                switch self {
                case .counted: "Учтено"
                case .partial: "Учтено частично"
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

    enum SkipReason: String, CaseIterable, Sendable {
        case accessDenied = "Нет доступа"
        case unavailable = "Не удалось прочитать"
        case dataless = "Не загружено из облака"
        case symbolicLink = "Символическая ссылка"
        case otherVolume = "Другой том"
        case unsupported = "Особый тип файла"

        var title: String { rawValue }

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
        case .accessDenied: "macOS не дала доступ к этой папке."
        case .dataless: "Папка не загружена на этот Mac. Анализ не запрашивает загрузку."
        case .notDirectory: "Выберите папку напрямую, без символической ссылки."
        case .cannotPreventDownload: "Не удалось включить защиту от автоматической загрузки из облака."
        case .sizeOutOfRange: "Общий размер файлов превышает диапазон подсчёта."
        }
    }
}

protocol FolderScanning: Sendable {
    func scan(_ folder: URL) -> AsyncThrowingStream<ScanReport.Batch, any Error>
}
