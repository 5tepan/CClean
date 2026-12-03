import Foundation
import Testing

private enum TestError: Error { case timeout }

private struct StreamScanner: FolderScanning {
    let streams: [URL: AsyncThrowingStream<ScanReport.Batch, any Error>]
    func scan(_ folder: URL) -> AsyncThrowingStream<ScanReport.Batch, any Error> { streams[folder]! }
}

@MainActor
@Suite
struct SearchTests {
    private let first = URL(filePath: "/fixtures/first")
    private let second = URL(filePath: "/fixtures/second")

    @Test
    func latestQueryWinsAndSortAppliesToMatches() async throws {
        let stream = AsyncThrowingStream<ScanReport.Batch, any Error>.makeStream()
        let model = FolderScanModel(scanner: StreamScanner(streams: [first: stream.stream]))
        model.start(first)
        stream.continuation.yield(batch(first, [("Résumé-2", 40), ("Notes", 500), ("Résumé-10", 2)]))
        stream.continuation.finish()
        try await waitFor { if case .finished = model.phase { !model.isSorting } else { false } }

        model.setSearchText("Notes")
        model.setSearchText("   resume ")
        try await waitFor { !model.isSearching }
        #expect(model.visibleEntries.map(\.name) == ["Résumé-2", "Résumé-10"])

        model.setSortOrder(.smallestFirst)
        try await waitFor { !model.isSorting && !model.isSearching }
        #expect(model.visibleEntries.map(\.name) == ["Résumé-10", "Résumé-2"])

        model.setSearchText("nothing")
        try await waitFor { !model.isSearching }
        #expect(model.visibleEntries.isEmpty)
        model.setSearchText("  ")
        #expect(model.visibleEntries.count == 3)
    }

    @Test
    func matchingUpdatesArriveDuringScanAndResetOnNewFolder() async throws {
        let stream = AsyncThrowingStream<ScanReport.Batch, any Error>.makeStream()
        let next = AsyncThrowingStream<ScanReport.Batch, any Error>.makeStream()
        let model = FolderScanModel(scanner: StreamScanner(streams: [first: stream.stream, second: next.stream]))
        model.start(first)
        model.setSearchText("cache")
        stream.continuation.yield(batch(first, [("Cache.one", 7), ("Note", 9)]))
        try await waitFor { model.visibleEntries.count == 1 }
        stream.continuation.yield(batch(first, [("cache.two", 10)]))
        try await waitFor { model.visibleEntries.count == 2 }
        stream.continuation.finish()
        try await waitFor { if case .finished = model.phase { true } else { false } }
        model.setSearchText("first")
        model.start(second)
        next.continuation.yield(batch(second, [("new", 1)]))
        next.continuation.finish()
        try await waitFor { model.visibleEntries.first?.name == "new" }
        #expect(model.searchText.isEmpty)
        #expect(model.folder == second)
    }

    private func batch(_ root: URL, _ values: [(String, Int64)]) -> ScanReport.Batch {
        .init(
            entries: values.map {
                .init(url: root.appending(path: $0.0), category: .file, bytes: $0.1, status: .counted)
            },
            progress: .init(),
            skippedItems: []
        )
    }

    private func waitFor(_ predicate: @MainActor () -> Bool) async throws {
        for _ in 0..<500 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        throw TestError.timeout
    }
}
