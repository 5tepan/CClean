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
        case failed(title: String, message: String)
    }

    enum SortOrder: String, CaseIterable {
        case largestFirst = "Сначала крупные"
        case smallestFirst = "Сначала мелкие"
        case name = "По имени"
    }

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "dev.5tepan.cclean",
        category: "FolderScan"
    )

    private(set) var phase: Phase = .idle
    private(set) var folder: URL?
    private(set) var report = ScanReport()
    private(set) var sortOrder: SortOrder = .largestFirst
    var isSorting: Bool { sortTask != nil }

    private let scanner: any FolderScanning
    @ObservationIgnored private var scanTask: Task<Void, Never>?
    private var sortTask: Task<Void, Never>?

    init(scanner: any FolderScanning) {
        self.scanner = scanner
    }

    func start(_ folder: URL) {
        guard scanTask == nil else { return }
        sortTask?.cancel()
        sortTask = nil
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
            if case .failed = phase { return }
            sortEntries()
        }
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
        let title: String
        switch error as? FolderScanError {
        case .accessDenied: title = "Доступ к папке ограничен"
        case .dataless: title = "Папка находится в облаке"
        default: title = "Не удалось прочитать папку"
        }
        return .failed(title: title, message: error.localizedDescription)
    }

    private static func log(_ error: any Error, folder: URL) {
        let details = error as NSError
        logger.error(
            "Folder scan failed for \(folder.path, privacy: .private): \(details.domain, privacy: .private) (\(details.code))"
        )
    }
}
