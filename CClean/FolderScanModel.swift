import Foundation
import OSLog
import Observation

@MainActor
@Observable
final class FolderScanModel {
    enum Phase {
        case idle
        case scanning(cancelling: Bool)
        case finished
        case cancelled
        case failed(title: LocalizedStringResource, message: String, diagnostic: DiagnosticCode)
    }

    enum DiagnosticCode: String {
        case accessDenied = "scan.access-denied"
        case cloudOnly = "scan.cloud-only"
        case notDirectory = "scan.not-directory"
        case cloudPolicy = "scan.cloud-policy"
        case sizeOverflow = "scan.size-overflow"
        case unreadable = "scan.unreadable"
    }

    var diagnosticCode: DiagnosticCode? {
        if case .failed(_, _, let code) = phase { return code }
        return nil
    }

    enum SortOrder: CaseIterable {
        case largestFirst, smallestFirst, name

        var title: LocalizedStringResource {
            switch self {
            case .largestFirst: "Largest First"
            case .smallestFirst: "Smallest First"
            case .name: "By Name"
            }
        }
    }

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "dev.5tepan.cclean",
        category: "FolderScan"
    )

    private(set) var phase: Phase = .idle
    private(set) var folder: URL?
    private(set) var report = ScanReport()
    private(set) var sortOrder: SortOrder = .largestFirst
    private(set) var searchText = ""
    private(set) var largestFolders: [ScanReport.Entry] = []
    private(set) var previousScan: ScanReport.Snapshot?
    private(set) var history = ScanHistory.Contents()
    private(set) var historyError: String?
    var isSorting: Bool { sortTask != nil }
    var isSearching: Bool { searchTask != nil }
    var visibleEntries: [ScanReport.Entry] { query.isEmpty ? report.entries : matches }

    private var query: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var matches: [ScanReport.Entry] = []

    private let scanner: any FolderScanning
    private let historyStore: ScanHistory?
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    @ObservationIgnored private var recentScans: [ScanHistory.Record] = []
    private var sortTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?

    init(scanner: any FolderScanning, historyStore: ScanHistory? = nil) {
        self.scanner = scanner
        self.historyStore = historyStore
        refreshHistory()
    }

    func start(_ folder: URL) {
        guard scanTask == nil else { return }
        sortTask?.cancel()
        sortTask = nil
        searchTask?.cancel()
        searchTask = nil
        searchText = ""
        matches = []
        largestFolders = []
        refreshHistory()
        let folderKey = ScanHistory.key(for: folder)
        let local = recentScans.first { $0.folderKey == folderKey }?.snapshot
        let saved = history.records.first { $0.folderKey == folderKey }?.snapshot
        previousScan = [local, saved].compactMap { $0 }.max { $0.date < $1.date }
        self.folder = folder
        report = ScanReport()
        phase = .scanning(cancelling: false)

        scanTask = Task { [weak self, scanner] in
            var outcome = Phase.finished
            do {
                try Task.checkCancellation()
                for try await batch in scanner.scan(folder) {
                    try Task.checkCancellation()
                    self?.report.entries.append(contentsOf: batch.entries)
                    self?.report.progress = batch.progress
                    self?.report.skippedItems.append(contentsOf: batch.skippedItems)
                    if !batch.entries.isEmpty {
                        self?.addLargestFolders(from: batch.entries)
                        self?.updateMatches()
                    }
                }
            } catch is CancellationError {
                outcome = .cancelled
            } catch {
                if !Task.isCancelled {
                    Self.log(error, folder: folder)
                    outcome = Self.failurePhase(error)
                }
            }

            guard let self else { return }
            phase = Task.isCancelled ? .cancelled : outcome
            scanTask = nil
            if case .finished = phase, report.progress.incompleteCount == 0 {
                remember(
                    .init(
                        folder: folder,
                        snapshot: .init(
                            totalBytes: report.progress.totalBytes, fileCount: report.progress.fileCount, date: .now)
                    )
                )
            }
            if case .failed = phase { return }
            sortEntries()
        }
    }

    func refreshHistory() {
        guard let historyStore else { return }
        do {
            history = try historyStore.load()
            historyError = nil
        } catch {
            history = .init()
            historyError = error.localizedDescription
        }
    }

    func setKeepsHistory(_ enabled: Bool) {
        changeHistory { $0.enabled = enabled }
    }

    func clearHistory() {
        recentScans.removeAll()
        previousScan = nil
        changeHistory(resettingInvalidContents: true) { $0.records.removeAll() }
    }

    private func remember(_ record: ScanHistory.Record) {
        recentScans.removeAll { $0.folderKey == record.folderKey }
        recentScans.insert(record, at: 0)
        if recentScans.count > ScanHistory.limit { recentScans.removeLast() }

        if history.enabled {
            changeHistory { history in
                guard history.enabled else { return }
                history.records.insert(record, at: 0)
                if history.records.count > ScanHistory.limit { history.records.removeLast() }
            }
        }
    }

    private func changeHistory(
        resettingInvalidContents: Bool = false,
        _ change: (inout ScanHistory.Contents) -> Void
    ) {
        guard let historyStore else { return }
        do {
            history = try historyStore.update(resettingInvalidContents: resettingInvalidContents, change)
            historyError = nil
        } catch {
            historyError = error.localizedDescription
        }
    }

    private func addLargestFolders(from entries: [ScanReport.Entry]) {
        var top = largestFolders
        for entry in entries {
            guard entry.category == .folder, let size = entry.bytes else { continue }
            let index = top.firstIndex { ($0.bytes ?? 0) < size } ?? top.endIndex
            guard index < 5 else { continue }
            top.insert(entry, at: index)
            if top.count > 5 { top.removeLast() }
        }
        largestFolders = top
    }

    func cancel() {
        guard let scanTask, case .scanning(cancelling: false) = phase else { return }
        phase = .scanning(cancelling: true)
        scanTask.cancel()
    }

    func setSortOrder(_ order: SortOrder) {
        sortOrder = order
        if scanTask == nil { sortEntries() }
    }

    func setSearchText(_ text: String) {
        guard searchText != text else { return }
        let previousQuery = query
        searchText = text
        guard query != previousQuery else { return }
        matches = []
        updateMatches()
    }

    private func updateMatches() {
        searchTask?.cancel()
        let query = query
        guard !query.isEmpty, !report.entries.isEmpty else {
            searchTask = nil
            return
        }

        let entries = report.entries
        searchTask = Task { [weak self] in
            guard
                let matches = try? await Self.matchingEntries(entries, query: query),
                !Task.isCancelled
            else { return }
            self?.matches = matches
            self?.searchTask = nil
        }
    }

    @concurrent
    private static func matchingEntries(_ entries: [ScanReport.Entry], query: String) async throws
        -> [ScanReport.Entry]
    {
        try entries.filter {
            try Task.checkCancellation()
            return $0.name.localizedStandardContains(query)
        }
    }

    func pickerFailed(_ error: any Error) {
        let details = error as NSError
        guard scanTask == nil, !(details.domain == NSCocoaErrorDomain && details.code == NSUserCancelledError) else {
            return
        }
        phase = Self.failurePhase(error)
    }

    private func sortEntries() {
        sortTask?.cancel()
        let entries = report.entries
        guard entries.count > 1 else {
            sortTask = nil
            return
        }

        let order = sortOrder
        sortTask = Task { [weak self] in
            guard
                let sorted = try? await Self.sortedEntries(entries, by: order),
                !Task.isCancelled
            else { return }
            self?.report.entries = sorted
            self?.sortTask = nil
            self?.updateMatches()
        }
    }

    @concurrent
    private static func sortedEntries(_ entries: [ScanReport.Entry], by order: SortOrder) async throws
        -> [ScanReport.Entry]
    {
        try entries.sorted { first, second in
            try Task.checkCancellation()
            if order != .name {
                switch (first.bytes, second.bytes) {
                case (let a?, let b?) where a != b: return order == .largestFirst ? a > b : a < b
                case (_?, nil): return true
                case (nil, _?): return false
                default: break
                }
            }
            return first.name.localizedStandardCompare(second.name) == .orderedAscending
        }
    }

    private static func failurePhase(_ error: any Error) -> Phase {
        let details: (LocalizedStringResource, DiagnosticCode)
        switch error as? FolderScanError {
        case .accessDenied: details = ("Folder Access Is Restricted", .accessDenied)
        case .dataless: details = ("Folder Is Stored in the Cloud", .cloudOnly)
        case .notDirectory: details = ("Could Not Read Folder", .notDirectory)
        case .cannotPreventDownload: details = ("Could Not Read Folder", .cloudPolicy)
        case .sizeOutOfRange: details = ("Could Not Read Folder", .sizeOverflow)
        case nil: details = ("Could Not Read Folder", .unreadable)
        }
        return .failed(title: details.0, message: error.localizedDescription, diagnostic: details.1)
    }

    private static func log(_ error: any Error, folder: URL) {
        let details = error as NSError
        logger.error(
            "Folder scan failed for \(folder.path, privacy: .private): \(details.domain, privacy: .private) (\(details.code))"
        )
    }
}
