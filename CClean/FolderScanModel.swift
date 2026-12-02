import Foundation
import OSLog
import Observation

@MainActor
@Observable
final class FolderScanModel {
    enum Phase {
        case idle
        case scanning(cancelling: Bool)
        case finished(ScanReport)
        case failed(String)
    }

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "dev.5tepan.cclean",
        category: "FolderScan"
    )

    private(set) var phase: Phase = .idle
    private(set) var folder: URL?

    private let scanner: any FolderScanning
    @ObservationIgnored private var scanTask: Task<Void, Never>?

    init(scanner: any FolderScanning) {
        self.scanner = scanner
    }

    func start(_ folder: URL) {
        guard scanTask == nil else { return }
        self.folder = folder
        phase = .scanning(cancelling: false)

        scanTask = Task { [weak self, scanner] in
            let outcome: Phase
            do {
                outcome = .finished(try await scanner.scan(folder))
            } catch is CancellationError {
                outcome = .idle
            } catch {
                if !Task.isCancelled {
                    Self.log(error, folder: folder)
                }
                outcome = .failed(error.localizedDescription)
            }

            self?.phase = Task.isCancelled ? .idle : outcome
            self?.scanTask = nil
        }
    }

    func cancel() {
        guard let scanTask, case .scanning(cancelling: false) = phase else { return }
        phase = .scanning(cancelling: true)
        scanTask.cancel()
    }

    func pickerFailed(_ error: any Error) {
        guard scanTask == nil else { return }
        phase = .failed(error.localizedDescription)
    }

    private static func log(_ error: any Error, folder: URL) {
        let details = error as NSError
        logger.error(
            "Folder scan failed for \(folder.path, privacy: .private): \(details.domain, privacy: .private) (\(details.code))"
        )
    }
}
