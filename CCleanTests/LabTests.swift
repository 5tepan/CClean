import Foundation
import Testing

struct LabTests {
    @Test
    func reviewOnlyIncludesSelectedUniqueSamples() async throws {
        try await withFixture { lab, _ in
            let samples = try await lab.makeSamples()
            let chosen = samples[1]
            let plan = try await lab.prepare(selection: [chosen.id, UUID()], from: samples + samples)
            #expect(plan.items.map(\.id) == [chosen.id])
            await #expect(throws: CleanupLab.Failure.noSamples) { try await lab.prepare(selection: [], from: samples) }
        }
    }

    @Test
    func renamedAndReplacedSourcesAreSkippedWithoutTouchingOtherFiles() async throws {
        try await withFixture { lab, _ in
            let samples = try await lab.makeSamples()
            let plan = try await lab.prepare(selection: Set(samples.map(\.id)), from: samples)
            let first = lab.samplesFolder.appending(path: samples[0].name)
            let second = lab.samplesFolder.appending(path: samples[1].name)
            let relocated = lab.samplesFolder.appending(path: "renamed.txt")
            try FileManager.default.moveItem(at: first, to: relocated)
            try FileManager.default.removeItem(at: second)
            try Data("replacement".utf8).write(to: second)
            let record = try await lab.execute(plan)
            #expect(record.items.allSatisfy { $0.state == .skipped && $0.reason == .changed })
            #expect(try Data(contentsOf: second) == Data("replacement".utf8))
            #expect(FileManager.default.fileExists(atPath: relocated.path))
            #expect(try await lab.refresh(samples).isEmpty)
        }
    }

    @Test
    func symbolicLinksDoNotReachAnOutsideFile() async throws {
        try await withFixture { lab, root in
            let sample = try await lab.makeSamples()[0]
            let source = lab.samplesFolder.appending(path: sample.name)
            let outside = root.appending(path: "outside.txt")
            try Data("keep".utf8).write(to: outside)
            try FileManager.default.removeItem(at: source)
            try FileManager.default.createSymbolicLink(at: source, withDestinationURL: outside)
            let plan = try await lab.prepare(selection: [sample.id], from: [sample])
            let record = try await lab.execute(plan)
            #expect(record.items.first?.reason == .changed)
            #expect(try Data(contentsOf: outside) == Data("keep".utf8))
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: source.path) == outside.path)
        }
    }

    @Test
    func writeAccessRevokedAfterReviewLeavesSampleInPlace() async throws {
        try await withFixture { lab, _ in
            let sample = try await lab.makeSamples()[0]
            let plan = try await lab.prepare(selection: [sample.id], from: [sample])
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: lab.samplesFolder.path)
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: lab.samplesFolder.path)
            }
            let record = try await lab.execute(plan)
            #expect(record.items.first?.state == .skipped)
            #expect(record.items.first?.reason == .access)
            #expect(FileManager.default.fileExists(atPath: lab.samplesFolder.appending(path: sample.name).path))
        }
    }

    @Test
    func cancellationIsPersistedAndPlanCannotReplay() async throws {
        try await withFixture { lab, _ in
            let samples = try await lab.makeSamples()
            let plan = try await lab.prepare(selection: Set(samples.map(\.id)), from: samples)
            let attempt = Task {
                try? await Task.sleep(for: .seconds(1))
                return try await lab.execute(plan)
            }
            attempt.cancel()
            let record = try await attempt.value
            #expect(record.items.allSatisfy { $0.state == .interrupted })
            #expect(try await lab.refresh(samples).count == 2)
            await #expect(throws: CleanupLab.Failure.alreadyRun) { try await lab.execute(plan) }
        }
    }

    @Test
    func restartReconcilesInterruptedAndUncertainAttemptsWithoutMovingAnything() async throws {
        try await withFixture { lab, root in
            let samples = try await lab.makeSamples()
            let labRoot = root.appending(path: "Lab")
            let id = UUID()
            let record = CleanupLab.Record(
                id: id, started: .now, version: 1,
                items: samples.map {
                    .init(sample: $0, state: .moving)
                })
            try JSONEncoder().encode(record).write(to: labRoot.appending(path: "\(id.uuidString).json"))
            let missingSource = lab.samplesFolder.appending(path: samples[1].name)
            let relocated = root.appending(path: "relocated.txt")
            try FileManager.default.moveItem(at: missingSource, to: relocated)
            let restarted = CleanupLab(root: labRoot)
            let loaded = try await restarted.history()[0]
            #expect(loaded.items.map(\.state) == [.interrupted, .uncertain])
            #expect(loaded.items.map(\.reason) == [.sourceIntact, .missingReceipt])
            #expect(try await restarted.history()[0].items.map(\.state) == [.interrupted, .uncertain])
            #expect(FileManager.default.fileExists(atPath: relocated.path))
            #expect(try await restarted.refresh(samples).map(\.id) == [samples[0].id])
        }
    }

    @Test
    func concurrentAttemptsOnlyRecordOneExecutionPerPlan() async throws {
        try await withFixture { lab, _ in
            let sample = try await lab.makeSamples()[0]
            let plan = try await lab.prepare(selection: [sample.id], from: [sample])
            let path = lab.samplesFolder.appending(path: sample.name)
            try Data("changed".utf8).write(to: path)
            async let first = try? lab.execute(plan)
            async let second = try? lab.execute(plan)
            let accepted = await [first, second].compactMap { $0 }
            #expect(accepted.count == 1)
            #expect(accepted.first?.items.first?.state == .skipped)
            #expect(try await lab.history().count == 1)
            #expect(try Data(contentsOf: path) == Data("changed".utf8))
        }
    }

    private func withFixture(_ body: (CleanupLab, URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "CCleanTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(CleanupLab(root: root.appending(path: "Lab")), root)
    }
}
