import SwiftUI
import UniformTypeIdentifiers

@main
struct CCleanApp: App {
    var body: some Scene {
        Window("CClean", id: "main") {
            ScanView()
                .frame(minWidth: 560, minHeight: 420)
        }
        .defaultSize(width: 720, height: 520)
    }
}

private struct ScanView: View {
    @State private var showsFolderPicker = false
    @State private var folder: URL?
    @State private var report: ScanReport?
    @State private var error: String?
    @State private var scan: Task<ScanReport, Error>?
    @State private var isCancelling = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Анализ папки").font(.title2.bold())
                    if let folder {
                        Text(folder.path)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
                Spacer()
                if let scan {
                    Button(isCancelling ? "Останавливается…" : "Отменить") {
                        isCancelling = true
                        scan.cancel()
                    }
                    .disabled(isCancelling)
                } else {
                    Button("Выбрать папку…") { showsFolderPicker = true }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }

            Divider()

            if scan != nil {
                ProgressView("Чтение размеров файлов…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let error {
                ContentUnavailableView(
                    "Не удалось прочитать папку",
                    systemImage: "exclamationmark.triangle",
                    description: Text(error)
                )
            } else if let report {
                Text("Размер файлов · \(report.totalBytes.formatted(.byteCount(style: .file)))")
                    .font(.headline)
                if report.hasUnreadableItems {
                    Label("Часть элементов недоступна. Итог неполный.", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                }
                if report.entries.isEmpty {
                    ContentUnavailableView("Нет доступных файлов и папок", systemImage: "folder")
                } else {
                    Table(report.entries) {
                        TableColumn("Имя", value: \.name)
                        TableColumn("Размер") { entry in
                            Text(entry.bytes.formatted(.byteCount(style: .file)))
                                .monospacedDigit()
                        }
                        .width(130)
                    }
                }
            } else {
                ContentUnavailableView(
                    "Выберите папку для анализа",
                    systemImage: "folder",
                    description: Text("Например, ~/Library/Caches. CClean покажет размеры файлов и папок. Ваши данные останутся на месте.")
                )
            }
        }
        .padding(24)
        .fileImporter(isPresented: $showsFolderPicker, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder):
                startScan(folder)
            case .failure(let error):
                self.error = error.localizedDescription
            }
        }
        .onDisappear { scan?.cancel() }
    }

    private func startScan(_ folder: URL) {
        self.folder = folder
        report = nil
        error = nil

        let scan = Task.detached(priority: .userInitiated) { try FolderScanner.scan(folder) }
        self.scan = scan

        Task {
            defer {
                self.scan = nil
                isCancelling = false
            }
            do {
                let result = try await scan.value
                if !scan.isCancelled { report = result }
            } catch is CancellationError {
                return
            } catch {
                if !scan.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
