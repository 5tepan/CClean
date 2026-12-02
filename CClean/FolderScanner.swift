import Darwin
import Foundation
import os

struct FolderScanner: FolderScanning {
    private static let queue = DispatchQueue(label: "dev.5tepan.cclean.folder-scan", qos: .userInitiated)

    func scan(_ folder: URL) -> AsyncThrowingStream<ScanReport.Batch, any Error> {
        AsyncThrowingStream { stream in
            let cancelled = OSAllocatedUnfairLock(initialState: false)
            stream.onTermination = { _ in cancelled.withLock { $0 = true } }

            Self.queue.async {
                let scan = FolderTraversal(stream: stream, cancelled: cancelled)
                do {
                    try scan.run(folder)
                    stream.finish()
                } catch {
                    stream.finish(throwing: error)
                }
            }
        }
    }
}

private final class FolderTraversal {
    private typealias Reason = ScanReport.SkipReason
    private typealias Entry = ScanReport.Entry

    private let stream: AsyncThrowingStream<ScanReport.Batch, any Error>.Continuation
    private let cancelled: OSAllocatedUnfairLock<Bool>
    private var device: dev_t = 0
    private var linkedInodes: Set<ino_t> = []
    private var progress = ScanReport.Progress()
    private var entries: [Entry] = []
    private var skippedItems: [ScanReport.SkippedItem] = []
    private var recordedSkipCount = 0
    private var nextUpdate = ContinuousClock.now.advanced(by: .milliseconds(250))
    private var hasPublishedEntry = false

    init(
        stream: AsyncThrowingStream<ScanReport.Batch, any Error>.Continuation,
        cancelled: OSAllocatedUnfairLock<Bool>
    ) {
        self.stream = stream
        self.cancelled = cancelled
    }

    func run(_ folder: URL) throws {
        try checkCancellation()
        let hasAccess = folder.startAccessingSecurityScopedResource()
        defer { if hasAccess { folder.stopAccessingSecurityScopedResource() } }

        // A metadata lookup can materialize intermediate cloud folders. Prevent it on this worker thread.
        let policy = getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD)
        guard
            policy >= 0,
            setiopolicy_np(
                IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF
            ) == 0
        else { throw FolderScanError.cannotPreventDownload }
        defer {
            _ = setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_THREAD, policy)
        }

        do {
            try scanRoot(folder)
        } catch {
            switch Self.readFailure(error) {
            case .accessDenied: throw FolderScanError.accessDenied
            case .dataless: throw FolderScanError.dataless
            default: throw error
            }
        }
    }

    private func scanRoot(_ folder: URL) throws {
        let root = try Self.metadata(of: folder)
        guard (root.st_mode & S_IFMT) == S_IFDIR else { throw FolderScanError.notDirectory }
        guard !Self.isDataless(root) else { throw FolderScanError.dataless }
        device = root.st_dev

        var rootError: (any Error)?
        guard
            let children = FileManager.default.enumerator(
                at: folder,
                includingPropertiesForKeys: [],
                options: [.skipsSubdirectoryDescendants],
                errorHandler: { url, error in
                    if url.standardizedFileURL.path == folder.standardizedFileURL.path {
                        rootError = error
                        return false
                    }
                    self.recordSkip(url, reason: Self.readFailure(error))
                    return true
                }
            )
        else { throw CocoaError(.fileReadUnknown) }

        for case let url as URL in children {
            try checkCancellation()
            progress.currentItem = url.lastPathComponent
            entries.append(try scanEntry(url))
            publish()
        }
        try checkCancellation()
        if let rootError { throw rootError }
        progress.currentItem = nil
        publish(final: true)
    }

    private func scanEntry(_ url: URL) throws -> Entry {
        let bytesBefore = progress.totalBytes
        let filesBefore = progress.fileCount
        let missingBefore = progress.incompleteCount
        let (category, skipped) = try inspect(url)
        let failure = category == .folder && skipped == nil ? try scanContents(of: url) : skipped
        let status: Entry.Status
        let bytes: Int64?
        if let failure, progress.fileCount == filesBefore {
            status = .skipped(failure)
            bytes = nil
        } else {
            status = progress.incompleteCount > missingBefore ? .partial : .counted
            bytes = progress.totalBytes - bytesBefore
        }

        return Entry(
            url: url,
            category: category,
            bytes: bytes,
            status: status
        )
    }

    private func scanContents(of folder: URL) throws -> Reason? {
        var folderFailure: Reason?
        let folderPath = folder.standardizedFileURL.path
        guard
            let descendants = FileManager.default.enumerator(
                at: folder,
                includingPropertiesForKeys: [],
                options: [],
                errorHandler: { url, error in
                    let reason = Self.readFailure(error)
                    self.recordSkip(url, reason: reason)
                    if url.standardizedFileURL.path == folderPath {
                        folderFailure = reason
                        return false
                    }
                    return true
                }
            )
        else {
            recordSkip(folder, reason: .unavailable)
            return .unavailable
        }

        for case let url as URL in descendants {
            try checkCancellation()
            let (_, skipped) = try inspect(url)
            if skipped != nil {
                descendants.skipDescendants()
            }
            publish()
        }
        return folderFailure
    }

    private func inspect(_ url: URL) throws -> (Entry.Category, Reason?) {
        let item: stat
        do {
            item = try Self.metadata(of: url)
        } catch {
            let reason = Self.readFailure(error)
            recordSkip(url, reason: reason)
            return (.unknown, reason)
        }

        let kind: Entry.Category
        switch item.st_mode & S_IFMT {
        case S_IFDIR: kind = .folder
        case S_IFREG: kind = .file
        case S_IFLNK: kind = .link
        default: kind = .other
        }

        let reason: Reason?
        if kind == .link {
            reason = .symbolicLink
        } else if item.st_dev != device {
            reason = .otherVolume
        } else if Self.isDataless(item) {
            reason = .dataless
        } else if kind == .other {
            reason = .unsupported
        } else {
            reason = nil
        }

        if let reason {
            recordSkip(url, reason: reason)
        } else if kind == .file {
            let (total, overflow) = progress.totalBytes.addingReportingOverflow(item.st_size)
            guard !overflow, item.st_size >= 0 else { throw FolderScanError.sizeOutOfRange }
            progress.totalBytes = total
            progress.fileCount += 1
            if item.st_nlink > 1, !linkedInodes.insert(item.st_ino).inserted {
                progress.repeatedHardLinks += 1
            }
        }

        return (kind, reason)
    }

    private func recordSkip(_ url: URL, reason: Reason) {
        progress.skips[reason, default: 0] += 1
        if recordedSkipCount < 50 {
            skippedItems.append(.init(url: url, reason: reason))
            recordedSkipCount += 1
        }
    }

    private func publish(final: Bool = false) {
        let now = ContinuousClock.now
        guard final || (!hasPublishedEntry && !entries.isEmpty) || now >= nextUpdate else { return }
        stream.yield(.init(entries: entries, progress: progress, skippedItems: skippedItems))
        hasPublishedEntry = hasPublishedEntry || !entries.isEmpty
        entries.removeAll()
        skippedItems.removeAll()
        nextUpdate = now.advanced(by: .milliseconds(250))
    }

    private func checkCancellation() throws {
        if cancelled.withLock({ $0 }) { throw CancellationError() }
    }

    private static func metadata(of url: URL) throws -> stat {
        try url.withUnsafeFileSystemRepresentation { path in
            guard let path else { throw CocoaError(.fileReadInvalidFileName) }
            var item = stat()
            guard lstat(path, &item) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            return item
        }
    }

    private static func isDataless(_ item: stat) -> Bool {
        item.st_flags & UInt32(SF_DATALESS) != 0
    }

    private static func readFailure(_ error: any Error) -> Reason {
        let error = error as NSError
        if error.domain == NSPOSIXErrorDomain {
            switch Int32(error.code) {
            case EACCES, EPERM: return .accessDenied
            case EDEADLK: return .dataless
            default: break
            }
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            let reason = readFailure(underlying)
            if reason != .unavailable { return reason }
        }
        if error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoPermissionError {
            return .accessDenied
        }
        return .unavailable
    }
}
