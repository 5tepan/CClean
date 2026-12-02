import SwiftUI
import UniformTypeIdentifiers

@main
struct CCleanApp: App {
    var body: some Scene {
        Window("CClean", id: "main") {
            ScanView(scanner: FolderScanner())
                .frame(minWidth: 560, minHeight: 420)
        }
        .defaultSize(width: 720, height: 520)
    }
}

@MainActor
private struct ScanView: View {
    @State private var showsFolderPicker = false
    @State private var model: FolderScanModel

    init(scanner: any FolderScanning) {
        _model = State(initialValue: FolderScanModel(scanner: scanner))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Анализ папки").font(.title2.bold())
                    if let folder = model.folder {
                        Text(folder.path)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
                Spacer()
                if case .scanning(let isCancelling) = model.phase {
                    Button(isCancelling ? "Останавливается…" : "Отменить", action: model.cancel)
                        .disabled(isCancelling)
                } else {
                    Button("Выбрать папку…") { showsFolderPicker = true }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                }
            }

            Divider()

            switch model.phase {
            case .idle:
                ContentUnavailableView(
                    "Выберите папку для анализа",
                    systemImage: "folder",
                    description: Text(
                        "Например, ~/Library/Caches. CClean покажет размеры файлов и папок. Ваши данные останутся на месте."
                    )
                )
            case .scanning:
                ProgressView("Чтение размеров файлов…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .finished(let report):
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
            case .failed(let message):
                ContentUnavailableView(
                    "Не удалось прочитать папку",
                    systemImage: "exclamationmark.triangle",
                    description: Text(message)
                )
            }
        }
        .padding(24)
        .fileImporter(isPresented: $showsFolderPicker, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder):
                model.start(folder)
            case .failure(let error):
                model.pickerFailed(error)
            }
        }
        .onDisappear(perform: model.cancel)
    }
}
