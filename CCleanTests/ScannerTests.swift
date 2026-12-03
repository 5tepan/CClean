import Darwin
import Foundation
import Testing

@Suite
struct ScannerTests {
    private let fm = FileManager.default
    private let scanner = FolderScanner()

    @Test
    func countsPathsAndExplainsSkipsWithoutFollowingThem() async throws {
        let root = try makeFolder()
        defer { try? fm.removeItem(at: root) }
        let folder = root.appending(path: "folder")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        let regular = root.appending(path: "regular")
        try Data(count: 12).write(to: regular)
        try fm.linkItem(at: regular, to: folder.appending(path: "hard-link"))
        try Data(count: 5).write(to: folder.appending(path: ".hidden"))
        try fm.createSymbolicLink(at: root.appending(path: "link"), withDestinationURL: folder)
        try fm.createSymbolicLink(at: folder.appending(path: "loop"), withDestinationURL: root)
        let fifo = root.appending(path: "fifo")
        #expect(mkfifo(fifo.path, 0o600) == 0)

        let report = try await readReport(root)
        #expect(report.progress.totalBytes == 29)
        #expect(report.progress.fileCount == 3)
        #expect(report.progress.repeatedHardLinks == 1)
        #expect(report.progress.skips == [.symbolicLink: 2, .unsupported: 1])
        #expect(report.progress.incompleteCount == 0)
        let entries = Dictionary(uniqueKeysWithValues: report.entries.map { ($0.name, $0) })
        #expect(entries["regular"]?.category == .file)
        #expect(entries["folder"]?.bytes == 17)
        #expect(entries["link"]?.category == .link)
        #expect(entries["link"]?.bytes == nil)
        if case .skipped(.symbolicLink) = entries["link"]?.status {} else { Issue.record("Expected a skipped link") }
    }

    @Test
    func permissionFailuresStayInReportAndRootFailureIsDistinct() async throws {
        let root = try makeFolder()
        defer { try? fm.removeItem(at: root) }
        let folder = root.appending(path: "folder")
        let nestedDenied = folder.appending(path: "denied")
        let denied = root.appending(path: "denied")
        try fm.createDirectory(at: nestedDenied, withIntermediateDirectories: true)
        try fm.createDirectory(at: denied, withIntermediateDirectories: true)
        for directory in [nestedDenied, denied] {
            try Data(count: 99).write(to: directory.appending(path: "hidden-data"))
            try fm.setAttributes([.posixPermissions: 0], ofItemAtPath: directory.path)
        }
        defer {
            for directory in [nestedDenied, denied] {
                try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            }
        }
        try Data(count: 7).write(to: folder.appending(path: "visible"))

        let report = try await readReport(root)
        #expect(report.progress.totalBytes == 7)
        #expect(report.progress.incompleteCount == 2)
        #expect(report.progress.skips == [.accessDenied: 2])
        #expect(report.skippedItems.map(\.url).count == 2)
        let entries = Dictionary(uniqueKeysWithValues: report.entries.map { ($0.name, $0) })
        if case .partial = entries["folder"]?.status {} else { Issue.record("Expected a partial folder") }
        #expect(entries["folder"]?.bytes == 7)
        if case .skipped(.accessDenied) = entries["denied"]?.status {} else { Issue.record("Expected denied access") }
        #expect(entries["denied"]?.bytes == nil)
        await #expect(throws: FolderScanError.accessDenied) { try await self.readReport(denied) }
    }

    @Test
    func emptyAndInvalidRootsAreDistinct() async throws {
        let root = try makeFolder()
        defer { try? fm.removeItem(at: root) }
        let report = try await readReport(root)
        #expect(report.entries.isEmpty)
        #expect(report.progress.skipCount == 0)
        let link = root.appending(path: "link")
        try fm.createSymbolicLink(at: link, withDestinationURL: root)
        await #expect(throws: FolderScanError.notDirectory) { try await self.readReport(link) }
        await #expect(throws: (any Error).self) { try await self.readReport(root.appending(path: "missing")) }
    }

    @Test
    func skipSummaryCountsEveryItemAndCapsExamples() async throws {
        let root = try makeFolder()
        defer { try? fm.removeItem(at: root) }
        for index in 0..<72 {
            try fm.createSymbolicLink(at: root.appending(path: "link-\(index)"), withDestinationURL: root)
        }
        let report = try await readReport(root)
        #expect(report.progress.skips[.symbolicLink] == 72)
        #expect(report.entries.count == 72)
        #expect(report.skippedItems.count == 50)
    }

    @Test
    func deepFoldersAndLongUnicodeNamesAreCounted() async throws {
        let root = try makeFolder()
        defer { try? fm.removeItem(at: root) }
        var nested = root
        for index in 0..<40 {
            nested.append(path: "level-\(index)")
        }
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        let longName = String(repeating: "данные-", count: 15) + ".txt"
        try Data(count: 47).write(to: nested.appending(path: longName))
        let report = try await readReport(root)
        #expect(report.entries.map(\.name) == ["level-0"])
        #expect(report.progress.totalBytes == 47)
        #expect(report.progress.incompleteCount == 0)
    }

    @Test
    func cancellationAfterInitialBatchAllowsAnotherScan() async throws {
        let root = try makeFolder()
        defer { try? fm.removeItem(at: root) }
        for index in 0..<3_000 {
            try Data([1]).write(to: root.appending(path: "file-\(index)"))
        }
        let scanner = self.scanner
        let task = Task {
            var entries = 0
            for try await batch in scanner.scan(root) {
                entries += batch.entries.count
                withUnsafeCurrentTask { $0?.cancel() }
            }
            return entries
        }
        let entries = try await task.value
        #expect(entries > 0 && entries < 3_000)
        #expect(try await readReport(root).entries.count == 3_000)
    }

    private func readReport(_ root: URL) async throws -> ScanReport {
        var report = ScanReport()
        for try await batch in scanner.scan(root) {
            report.entries.append(contentsOf: batch.entries)
            report.progress = batch.progress
            report.skippedItems.append(contentsOf: batch.skippedItems)
        }
        return report
    }

    private func makeFolder() throws -> URL {
        let folder = fm.temporaryDirectory.appending(path: "cclean-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }
}
