import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct CCleanApp: App {
    var body: some Scene {
        Window("CClean", id: "main") {
            ScanView(scanner: FolderScanner())
                .frame(minWidth: 760, minHeight: 450)
        }
        .defaultSize(width: 880, height: 560)
    }
}

@MainActor
private struct ScanView: View {
    @State private var showsFolderPicker = false
    @State private var showsSkips = false
    @State private var selectedEntry: URL?
    @State private var model: FolderScanModel

    init(scanner: any FolderScanning) {
        _model = State(initialValue: FolderScanModel(scanner: scanner))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            Divider()

            switch model.phase {
            case .idle:
                ContentUnavailableView(
                    "Выберите папку для анализа",
                    systemImage: "folder",
                    description: Text("Например, ~/Library/Caches. CClean покажет размеры файлов и папок.")
                )
            case .scanning(let cancelling):
                reportView(scanning: true, cancelling: cancelling)
            case .finished:
                reportView(scanning: false)
            case .cancelled:
                Label("Сканирование отменено. Показаны собранные результаты.", systemImage: "stop.circle")
                reportView(scanning: false, cancelled: true)
            case .failed(let title, let message):
                ContentUnavailableView(title, systemImage: "exclamationmark.triangle", description: Text(message))
            }
        }
        .padding(24)
        .fileImporter(isPresented: $showsFolderPicker, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder): startScan(folder)
            case .failure(let error): model.pickerFailed(error)
            }
        }
        .sheet(isPresented: $showsSkips) {
            skippedItemsView
        }
        .onDisappear(perform: model.cancel)
    }

    private var header: some View {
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
            if case .scanning(let cancelling) = model.phase {
                Button(cancelling ? "Останавливается…" : "Отменить", action: model.cancel)
                    .disabled(cancelling)
            } else {
                if let folder = model.folder {
                    Button("Сканировать снова") { startScan(folder) }
                }
                Button("Выбрать папку…") { showsFolderPicker = true }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func reportView(scanning: Bool, cancelling: Bool = false, cancelled: Bool = false) -> some View {
        let progress = model.report.progress

        return VStack(alignment: .leading, spacing: 12) {
            if scanning {
                HStack {
                    ProgressView()
                        .controlSize(.small)
                    Text(cancelling ? "Остановка сканирования…" : "Сканирование…")
                    if let currentItem = progress.currentItem, !cancelling {
                        Text(currentItem)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Логический размер · \(progress.totalBytes.formatted(.byteCount(style: .file)))")
                        .font(.headline)
                    Text("Учтено файлов: \(progress.fileCount.formatted())")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if progress.skipCount > 0 {
                    Button("Пропуски: \(progress.skipCount.formatted())") { showsSkips = true }
                }
                if !scanning, !model.report.entries.isEmpty {
                    if model.isSorting {
                        ProgressView()
                            .controlSize(.small)
                            .accessibilityLabel("Сортировка отчёта")
                    }
                    Picker(
                        "Сортировка",
                        selection: Binding(get: { model.sortOrder }, set: { model.setSortOrder($0) })
                    ) {
                        ForEach(FolderScanModel.SortOrder.allCases, id: \.self) { order in
                            Text(order.rawValue).tag(order)
                        }
                    }
                    .fixedSize()
                }
            }

            if progress.incompleteCount > 0 {
                Label("Результат неполный. Причины указаны в пропусках.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
            if progress.repeatedHardLinks > 0 {
                Text("Жёсткие ссылки учтены по путям. Логический размер может превышать занятое место.")
                    .foregroundStyle(.secondary)
            }

            if !model.report.entries.isEmpty {
                resultsTable
            } else if scanning {
                Spacer()
            } else if cancelled {
                ContentUnavailableView("Нет собранных результатов", systemImage: "folder")
            } else if progress.skipCount > 0 {
                ContentUnavailableView("Нет доступных элементов", systemImage: "exclamationmark.triangle")
            } else {
                ContentUnavailableView("Папка пуста", systemImage: "folder")
            }
        }
    }

    private var resultsTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            Table(model.report.entries, selection: $selectedEntry) {
                TableColumn("Имя", value: \.name)
                    .width(min: 140, ideal: 280)
                TableColumn("Категория") { entry in
                    Text(entry.category.rawValue)
                }.width(105)
                TableColumn("Размер") { entry in
                    Text(entry.bytes?.formatted(.byteCount(style: .file)) ?? "—")
                        .monospacedDigit()
                }.width(95)
                TableColumn("Статус") { entry in
                    Text(entry.status.title)
                }.width(min: 130, ideal: 180)
            }
            Button("Показать в Finder", action: revealSelection)
                .disabled(selectedEntry == nil)
        }
    }

    private var skippedItemsView: some View {
        let progress = model.report.progress
        let examples = model.report.skippedItems

        return VStack(alignment: .leading, spacing: 12) {
            Text("Пропущенные элементы").font(.title2.bold())
            ForEach(ScanReport.SkipReason.allCases, id: \.self) { reason in
                if let count = progress.skips[reason] {
                    Text("\(reason.title) · \(count.formatted())")
                }
            }
            if !examples.isEmpty {
                if progress.skipCount > examples.count {
                    Text("Показаны первые \(examples.count.formatted()) из \(progress.skipCount.formatted()).")
                        .foregroundStyle(.secondary)
                }
                List(Array(examples.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.reason.title)
                        Text(item.url.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .frame(minHeight: 180)
            }
            HStack {
                Spacer()
                Button("Готово") { showsSkips = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(minWidth: 480, idealHeight: 460)
    }

    private func startScan(_ folder: URL) {
        selectedEntry = nil
        model.start(folder)
    }

    private func revealSelection() {
        guard let selectedEntry, let folder = model.folder else { return }
        let hasAccess = folder.startAccessingSecurityScopedResource()
        defer { if hasAccess { folder.stopAccessingSecurityScopedResource() } }
        NSWorkspace.shared.activateFileViewerSelecting([selectedEntry])
    }
}
