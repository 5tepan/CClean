#if DEBUG
    import Darwin
    import Foundation
    import os

    // This lab accepts only flat, app-generated samples. It is not a transfer backend for scan results.
    struct CleanupLab: Sendable {
        struct Fingerprint: Codable, Equatable, Sendable {
            let volume: Int32
            let inode: UInt64
            let birthSeconds: Int
            let birthNanos: Int
            let size: Int64
            let modifiedSeconds: Int
            let modifiedNanos: Int
            let changedSeconds: Int
            let changedNanos: Int

            init(_ value: stat) {
                volume = value.st_dev
                inode = value.st_ino
                birthSeconds = value.st_birthtimespec.tv_sec
                birthNanos = value.st_birthtimespec.tv_nsec
                size = value.st_size
                modifiedSeconds = value.st_mtimespec.tv_sec
                modifiedNanos = value.st_mtimespec.tv_nsec
                changedSeconds = value.st_ctimespec.tv_sec
                changedNanos = value.st_ctimespec.tv_nsec
            }
        }

        struct Sample: Codable, Identifiable, Sendable {
            let id: UUID
            let fingerprint: Fingerprint

            var name: String { "CClean-Lab-\(id.uuidString).txt" }
        }

        struct Plan: Identifiable, Sendable {
            let id: UUID
            let items: [Sample]
        }

        struct Record: Codable, Identifiable, Sendable {
            enum State: String, Codable, Sendable {
                case pending, moving, moved, skipped, interrupted, uncertain

                var title: LocalizedStringResource {
                    switch self {
                    case .pending, .moving: "Pending"
                    case .moved: "Moved to Trash"
                    case .skipped: "Skipped"
                    case .interrupted: "Interrupted"
                    case .uncertain: "Outcome Uncertain"
                    }
                }
            }

            enum Reason: String, Codable, Sendable {
                case changed, access, transfer, missingReceipt, sourceIntact, excluded

                var title: LocalizedStringResource {
                    switch self {
                    case .changed: "The sample was replaced, renamed, or changed."
                    case .access: "Could not verify access to the sample."
                    case .transfer: "The Trash operation failed."
                    case .missingReceipt: "The move could not be confirmed."
                    case .sourceIntact: "The original sample is still present."
                    case .excluded: "You excluded this sample from cleanup."
                    }
                }
            }

            struct Item: Codable, Identifiable, Sendable {
                let sample: Sample
                var state: State = .pending
                var reason: Reason?
                var trashURL: URL?

                var id: UUID { sample.id }
            }

            let id: UUID
            let started: Date
            let version: Int
            var items: [Item]
        }

        enum Failure: LocalizedError {
            case unavailable, alreadyRun, noSamples, journalVersion

            var errorDescription: String? {
                switch self {
                case .unavailable: String(localized: "The private lab folder is unavailable.")
                case .alreadyRun: String(localized: "Scan the samples again before confirming another move.")
                case .noSamples: String(localized: "Select at least one sample that is not excluded.")
                case .journalVersion: String(localized: "This history file uses an unsupported format.")
                }
            }
        }

        private static let queue = DispatchQueue(label: "dev.5tepan.cclean.cleanup-lab", qos: .userInitiated)
        private let root: URL

        init(
            root: URL = URL.applicationSupportDirectory.appending(
                path: "CClean-Cleanup-Lab", directoryHint: .isDirectory)
        ) {
            self.root = root
        }

        var samplesFolder: URL { root.appending(path: "Samples", directoryHint: .isDirectory) }

        func makeSamples() async throws -> [Sample] {
            try await onWorker {
                try withStore { store in
                    try (1...2).map { number in
                        let id = UUID()
                        let name = "CClean-Lab-\(id.uuidString).txt"
                        let url = store.samples.appending(path: name)
                        let contents = Data("CClean disposable lab sample \(id.uuidString) (\(number))\n".utf8)
                        try contents.write(to: url, options: .withoutOverwriting)
                        guard let fingerprint = try store.fingerprint(name) else { throw Failure.unavailable }
                        return Sample(id: id, fingerprint: fingerprint)
                    }
                }
            }
        }

        func refresh(_ samples: [Sample]) async throws -> [Sample] {
            try await onWorker {
                try withStore { store in
                    samples.filter { (try? store.fingerprint($0.name)) == $0.fingerprint }
                }
            }
        }

        func exclusions() async throws -> Set<UUID> {
            try await onWorker { try withStore { try $0.exclusions() } }
        }

        func setExcluded(_ sample: Sample, to isExcluded: Bool) async throws -> Set<UUID> {
            try await onWorker {
                try withStore { store in
                    var excluded = try store.exclusions()
                    if isExcluded { excluded.insert(sample.id) } else { excluded.remove(sample.id) }
                    try store.saveExclusions(excluded)
                    return excluded
                }
            }
        }

        func prepare(selection: Set<UUID>, from samples: [Sample]) async throws -> Plan {
            try await onWorker {
                try withStore { store in
                    let allowedSelection = selection.subtracting(try store.exclusions())
                    var seen = Set<UUID>()
                    let items = samples.filter { allowedSelection.contains($0.id) && seen.insert($0.id).inserted }
                    guard !items.isEmpty else { throw Failure.noSamples }
                    return Plan(id: UUID(), items: items)
                }
            }
        }

        func execute(_ plan: Plan) async throws -> Record {
            let cancelled = OSAllocatedUnfairLock(initialState: false)
            return try await withTaskCancellationHandler {
                try await onWorker {
                    try withStore { store in
                        try execute(plan, store: store, isCancelled: { cancelled.withLock { $0 } })
                    }
                }
            } onCancel: {
                cancelled.withLock { $0 = true }
            }
        }

        func history() async throws -> [Record] {
            try await onWorker {
                try withStore { store in
                    try store.records().map { record in
                        var recovered = record
                        for index in record.items.indices {
                            let item = record.items[index]
                            switch item.state {
                            case .pending:
                                recovered.items[index].state = .interrupted
                            case .moving:
                                let matchesSource =
                                    (try? store.fingerprint(item.sample.name)) == item.sample.fingerprint
                                recovered.items[index].state = matchesSource ? .interrupted : .uncertain
                                recovered.items[index].reason = matchesSource ? .sourceIntact : .missingReceipt
                            default:
                                continue
                            }
                        }
                        if record.items.contains(where: { $0.state == .pending || $0.state == .moving }) {
                            try store.save(recovered)
                        }
                        return recovered
                    }
                }
            }
        }

        private func execute(_ plan: Plan, store: Store, isCancelled: () -> Bool) throws -> Record {
            if try store.containsRecord(plan.id) { throw Failure.alreadyRun }
            let excluded = try store.exclusions()
            var record = Record(id: plan.id, started: .now, version: 1, items: plan.items.map { .init(sample: $0) })
            try store.save(record)

            for index in record.items.indices {
                if isCancelled() {
                    for remaining in index..<record.items.endIndex {
                        record.items[remaining].state = .interrupted
                    }
                    try store.save(record)
                    break
                }

                if excluded.contains(record.items[index].id) {
                    record.items[index].state = .skipped
                    record.items[index].reason = .excluded
                    try store.save(record)
                    continue
                }
                record.items[index].state = .moving
                try store.save(record)
                if isCancelled() {
                    for remaining in index..<record.items.endIndex {
                        record.items[remaining].state = .interrupted
                    }
                    try store.save(record)
                    break
                }

                record.items[index] = move(record.items[index], store: store)
                try store.save(record)
            }
            return record
        }

        private func move(_ item: Record.Item, store: Store) -> Record.Item {
            var result = item
            do {
                try store.verifyWritableSamples()
                guard try store.fingerprint(item.sample.name) == item.sample.fingerprint else {
                    result.state = .skipped
                    result.reason = .changed
                    return result
                }
            } catch {
                result.state = .skipped
                result.reason = .access
                return result
            }

            var destination: NSURL?
            let source = store.samples.appending(path: item.sample.name)
            do {
                try FileManager.default.trashItem(at: source, resultingItemURL: &destination)
                result.trashURL = destination as URL?
                if result.trashURL != nil, try store.sourceIsMissing(item.sample.name) {
                    result.state = .moved
                } else {
                    result.state = .uncertain
                    result.reason = .missingReceipt
                }
            } catch {
                let matchesSource = (try? store.fingerprint(item.sample.name)) == item.sample.fingerprint
                result.state = matchesSource ? .skipped : .uncertain
                result.reason = .transfer
            }
            return result
        }

        private func withStore<T>(_ body: (Store) throws -> T) throws -> T {
            try Store.withLockedStore(root: root, samples: samplesFolder, body)
        }

        private func onWorker<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
            try await withCheckedThrowingContinuation { continuation in
                Self.queue.async {
                    continuation.resume(with: Result(catching: operation))
                }
            }
        }
    }

    private struct Store {
        let root: URL
        let samples: URL
        let rootFD: Int32
        let samplesFD: Int32
        let device: dev_t

        static func withLockedStore<T>(root: URL, samples: URL, _ body: (Store) throws -> T) throws -> T {
            try FileManager.default.createDirectory(
                at: root.deletingLastPathComponent(), withIntermediateDirectories: true)
            try makeDirectory(root)
            let rootFD = try openDirectory(root)
            defer { close(rootFD) }

            let lock = openat(rootFD, ".lock", O_RDWR | O_CREAT | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC, 0o600)
            guard lock >= 0 else { throw CleanupLab.Failure.unavailable }
            defer { close(lock) }
            var lockStat = stat()
            guard fstat(lock, &lockStat) == 0,
                lockStat.st_uid == geteuid(), lockStat.st_mode & S_IFMT == S_IFREG,
                lockStat.st_nlink == 1, flock(lock, LOCK_EX) == 0
            else { throw CleanupLab.Failure.unavailable }

            try makeDirectory(samples)
            let samplesFD = try openDirectory(samples)
            defer { close(samplesFD) }
            var rootStat = stat()
            var samplesStat = stat()
            guard fstat(rootFD, &rootStat) == 0, fstat(samplesFD, &samplesStat) == 0,
                rootStat.st_dev == samplesStat.st_dev
            else { throw CleanupLab.Failure.unavailable }
            return try body(
                Store(root: root, samples: samples, rootFD: rootFD, samplesFD: samplesFD, device: rootStat.st_dev))
        }

        func verifyWritableSamples() throws {
            let current = try Self.openDirectory(samples)
            defer { close(current) }
            var heldStat = stat()
            var pathStat = stat()
            guard fstat(samplesFD, &heldStat) == 0, fstat(current, &pathStat) == 0,
                heldStat.st_dev == pathStat.st_dev, heldStat.st_ino == pathStat.st_ino,
                pathStat.st_mode & S_IWUSR != 0, faccessat(current, ".", W_OK, 0) == 0
            else { throw CleanupLab.Failure.unavailable }
        }

        func fingerprint(_ name: String) throws -> CleanupLab.Fingerprint? {
            var value = stat()
            guard fstatat(samplesFD, name, &value, AT_SYMLINK_NOFOLLOW) == 0 else {
                if errno == ENOENT { return nil }
                throw CleanupLab.Failure.unavailable
            }
            guard value.st_dev == device, value.st_mode & S_IFMT == S_IFREG, value.st_uid == geteuid(),
                value.st_nlink == 1,
                value.st_flags & UInt32(SF_DATALESS) == 0
            else { return nil }
            return CleanupLab.Fingerprint(value)
        }

        func sourceIsMissing(_ name: String) throws -> Bool {
            var value = stat()
            if fstatat(samplesFD, name, &value, AT_SYMLINK_NOFOLLOW) == 0 { return false }
            guard errno == ENOENT else { throw CleanupLab.Failure.unavailable }
            return true
        }

        func containsRecord(_ id: UUID) throws -> Bool {
            var value = stat()
            if fstatat(rootFD, recordName(id), &value, AT_SYMLINK_NOFOLLOW) == 0 { return true }
            guard errno == ENOENT else { throw CleanupLab.Failure.unavailable }
            return false
        }

        func save(_ record: CleanupLab.Record) throws {
            let url = root.appending(path: recordName(record.id))
            try JSONEncoder().encode(record).write(to: url, options: .atomic)
        }

        func exclusions() throws -> Set<UUID> {
            guard let data = try readControlledFile("ExcludedSamples.json") else { return [] }
            return try JSONDecoder().decode(Set<UUID>.self, from: data)
        }

        func saveExclusions(_ excluded: Set<UUID>) throws {
            let data = try JSONEncoder().encode(excluded)
            guard data.count <= 65_536 else { throw CleanupLab.Failure.unavailable }
            try data.write(to: root.appending(path: "ExcludedSamples.json"), options: .atomic)
        }

        func records() throws -> [CleanupLab.Record] {
            let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
            let records = try names.compactMap { name -> CleanupLab.Record? in
                guard name.hasSuffix(".json"), let id = UUID(uuidString: String(name.dropLast(5))),
                    name == recordName(id)
                else { return nil }
                guard let data = try readControlledFile(name) else { throw CleanupLab.Failure.unavailable }
                let record = try JSONDecoder().decode(CleanupLab.Record.self, from: data)
                guard record.version == 1, record.id == id else { throw CleanupLab.Failure.journalVersion }
                return record
            }
            return records.sorted { $0.started > $1.started }
        }

        private func readControlledFile(_ name: String) throws -> Data? {
            let fd = openat(rootFD, name, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
            if fd < 0 && errno == ENOENT { return nil }
            guard fd >= 0 else { throw CleanupLab.Failure.unavailable }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var value = stat()
            guard fstat(fd, &value) == 0, value.st_mode & S_IFMT == S_IFREG, value.st_uid == geteuid(),
                value.st_nlink == 1, value.st_size <= 65_536
            else { throw CleanupLab.Failure.unavailable }
            let data = try file.read(upToCount: 65_537) ?? Data()
            guard data.count <= 65_536 else { throw CleanupLab.Failure.unavailable }
            return data
        }

        private func recordName(_ id: UUID) -> String { "\(id.uuidString).json" }

        private static func makeDirectory(_ url: URL) throws {
            let result = url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return Int32(-1) }
                return mkdir(path, 0o700)
            }
            guard result == 0 || errno == EEXIST else { throw CleanupLab.Failure.unavailable }
        }

        private static func openDirectory(_ url: URL) throws -> Int32 {
            let fd = url.withUnsafeFileSystemRepresentation { path in
                guard let path else { return Int32(-1) }
                return open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            }
            guard fd >= 0 else { throw CleanupLab.Failure.unavailable }
            var value = stat()
            var volume = statfs()
            guard fstat(fd, &value) == 0, value.st_uid == geteuid(), value.st_mode & 0o077 == 0,
                fstatfs(fd, &volume) == 0, volume.f_flags & UInt32(MNT_LOCAL) != 0
            else {
                close(fd)
                throw CleanupLab.Failure.unavailable
            }
            return fd
        }
    }
#endif
