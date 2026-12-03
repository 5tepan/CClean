import CryptoKit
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

    func findDuplicates(in folder: URL) async throws -> ScanReport.DuplicateReport {
        try await review { try $0.findDuplicates(in: folder) }
    }

    func reviewAppData(in folder: URL, home: URL?, identifier: String) async throws -> AppDataReview {
        let locations = AppDataReview.locations(in: folder, home: home)
        guard !locations.isEmpty, let identifier = AppDataReview.identifier(from: identifier) else {
            throw FolderScanError.notDirectory
        }
        return try await review { try $0.reviewAppData(in: folder, identifier: identifier, locations: locations) }
    }

    private func review<T: Sendable>(_ operation: @escaping @Sendable (FolderTraversal) throws -> T) async throws -> T {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                Self.queue.async {
                    continuation.resume(
                        with: Result {
                            try operation(FolderTraversal(stream: nil, cancelled: cancelled))
                        })
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }
}

private final class FolderTraversal {
    private typealias Reason = ScanReport.SkipReason
    private typealias Entry = ScanReport.Entry

    private let stream: AsyncThrowingStream<ScanReport.Batch, any Error>.Continuation?
    private let cancelled: OSAllocatedUnfairLock<Bool>
    private var device: dev_t = 0
    private var linkedInodes: Set<ino_t> = []
    private var progress = ScanReport.Progress()
    private var entries: [Entry] = []
    private var skippedItems: [ScanReport.SkippedItem] = []
    private var recordedSkipCount = 0
    private var nextUpdate = ContinuousClock.now.advanced(by: .milliseconds(250))
    private var hasPublishedEntry = false
    private var duplicateCandidates: [Int64: [DuplicateCandidate]] = [:]
    private var duplicateHardLinks = 0

    init(
        stream: AsyncThrowingStream<ScanReport.Batch, any Error>.Continuation?,
        cancelled: OSAllocatedUnfairLock<Bool>
    ) {
        self.stream = stream
        self.cancelled = cancelled
    }

    func run(_ folder: URL) throws {
        try withReadScope(folder) { try scanRoot(folder) }
    }

    func findDuplicates(in folder: URL) throws -> ScanReport.DuplicateReport {
        try withReadScope(folder) {
            try scanRoot(folder)
            var groups: [ScanReport.DuplicateReport.Group] = []
            for (size, candidates) in duplicateCandidates where candidates.count > 1 {
                try checkCancellation()
                var matching: [SHA256.Digest: [URL]] = [:]
                for candidate in candidates {
                    try checkCancellation()
                    do {
                        let hash = try hashContents(of: candidate)
                        matching[hash, default: []].append(candidate.url)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        recordSkip(candidate.url, reason: Self.readFailure(error))
                    }
                }
                groups.append(
                    contentsOf: matching.values.filter { $0.count > 1 }.map {
                        .init(size: size, files: $0.sorted { $0.path < $1.path })
                    })
            }
            return .init(
                groups: groups.sorted {
                    $0.size == $1.size ? $0.files[0].path < $1.files[0].path : $0.size > $1.size
                },
                hardLinks: duplicateHardLinks,
                cloudItems: progress.skips[.dataless, default: 0],
                unreadableItems: progress.skips[.accessDenied, default: 0] + progress.skips[.unavailable, default: 0]
            )
        }
    }

    func reviewAppData(in folder: URL, identifier: String, locations: [AppDataReview.Location]) throws -> AppDataReview
    {
        try withReadScope(folder) {
            let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
            let rootFD = folder.withUnsafeFileSystemRepresentation { path in
                path.map { open($0, flags) } ?? -1
            }
            guard rootFD >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            defer { close(rootFD) }
            var root = stat()
            guard fstat(rootFD, &root) == 0 else { throw CocoaError(.fileReadUnknown) }
            guard !Self.isDataless(root) else { throw FolderScanError.dataless }

            var items: [AppDataReview.Item] = []
            var inaccessible: [AppDataReview.Location] = []
            let isLibrary = folder.lastPathComponent == "Library"
            for location in locations {
                try checkCancellation()
                let directory =
                    isLibrary ? folder.appending(path: location.rawValue, directoryHint: .isDirectory) : folder
                let fd = isLibrary ? openat(rootFD, location.rawValue, flags) : rootFD
                if fd < 0 {
                    if errno != ENOENT { inaccessible.append(location) }
                    continue
                }
                defer { if isLibrary { close(fd) } }
                var parent = stat()
                guard fstat(fd, &parent) == 0, parent.st_dev == root.st_dev, !Self.isDataless(parent) else {
                    inaccessible.append(location)
                    continue
                }
                var failed = false
                for name in location.names(for: identifier) {
                    var item = stat()
                    guard fstatat(fd, name, &item, AT_SYMLINK_NOFOLLOW) == 0 else {
                        if errno != ENOENT { failed = true }
                        continue
                    }
                    let expectedType = location == .preferences ? S_IFREG : S_IFDIR
                    guard item.st_mode & S_IFMT == expectedType, item.st_dev == root.st_dev, !Self.isDataless(item)
                    else {
                        failed = true
                        continue
                    }
                    items.append(.init(url: directory.appending(path: name), location: location))
                }
                if failed { inaccessible.append(location) }
            }
            return AppDataReview(items: items, inaccessibleLocations: inaccessible)
        }
    }

    private func withReadScope<T>(_ folder: URL, scan: () throws -> T) throws -> T {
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
            return try scan()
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
            let entry = try scanEntry(url)
            if stream != nil { entries.append(entry) }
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
            if stream == nil {
                if item.st_nlink > 1 {
                    duplicateHardLinks += 1
                } else {
                    duplicateCandidates[item.st_size, default: []].append(.init(url: url, metadata: item))
                }
            }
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
        guard let stream else { return }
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

    private struct DuplicateCandidate {
        let url: URL
        let metadata: stat

        func matches(_ current: stat) -> Bool {
            current.st_mode & S_IFMT == S_IFREG && current.st_nlink == 1
                && current.st_flags & UInt32(SF_DATALESS) == 0
                && current.st_dev == metadata.st_dev && current.st_ino == metadata.st_ino
                && current.st_size == metadata.st_size
                && current.st_birthtimespec.tv_sec == metadata.st_birthtimespec.tv_sec
                && current.st_birthtimespec.tv_nsec == metadata.st_birthtimespec.tv_nsec
                && current.st_mtimespec.tv_sec == metadata.st_mtimespec.tv_sec
                && current.st_mtimespec.tv_nsec == metadata.st_mtimespec.tv_nsec
                && current.st_ctimespec.tv_sec == metadata.st_ctimespec.tv_sec
                && current.st_ctimespec.tv_nsec == metadata.st_ctimespec.tv_nsec
        }
    }

    private func hashContents(of candidate: DuplicateCandidate) throws -> SHA256.Digest {
        let fd = candidate.url.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC) } ?? -1
        }
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var metadata = stat()
        guard fstat(fd, &metadata) == 0, candidate.matches(metadata) else { throw CocoaError(.fileReadUnknown) }
        var hash = SHA256()
        while true {
            try checkCancellation()
            guard let data = try file.read(upToCount: 256 * 1024), !data.isEmpty else { break }
            hash.update(data: data)
        }
        guard fstat(fd, &metadata) == 0, candidate.matches(metadata),
            try candidate.matches(Self.metadata(of: candidate.url))
        else { throw CocoaError(.fileReadUnknown) }
        return hash.finalize()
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
