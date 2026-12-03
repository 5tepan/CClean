import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
struct ScanView: View {
    private static let home = FileManager.default.homeDirectory(forUser: NSUserName())

    @State private var showsFolderPicker = false
    @State private var showsSkips = false
    @State private var showsDiagnostics = false
    @State private var showsOverview = false
    @State private var showsDuplicates = false
    @State private var showsAppData = false
    @State private var showsHistory = false
    @State private var selection: URL?
    @State private var model: FolderScanModel
    @FocusState private var searchFocused: Bool
    private let initialFolder: URL?

    init(scanner: any FolderScanning, initialFolder: URL? = nil) {
        self.initialFolder = initialFolder
        _model = State(initialValue: FolderScanModel(scanner: scanner, historyStore: .local))
    }

    var body: some View {
        Group {
            switch model.phase {
            case .idle:
                ScanWelcomeView(pickFolder: openFolder)
            case .scanning, .finished, .cancelled:
                reportContent
            case .failed(let title, let message, _):
                ContentUnavailableView {
                    Label {
                        Text(title)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                } description: {
                    Text(verbatim: message)
                } actions: {
                    Button("Open Folder…", action: openFolder)
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            if model.folder != nil {
                ToolbarItemGroup {
                    if case .scanning(let cancelling) = model.phase {
                        Button(action: model.cancel) {
                            if cancelling {
                                Label("Stopping…", systemImage: "stop.circle")
                            } else {
                                Label("Cancel Scan", systemImage: "stop.circle")
                            }
                        }
                        .disabled(cancelling)
                        .keyboardShortcut(.cancelAction)
                    } else {
                        Button(action: rescan) { Label("Scan Again", systemImage: "arrow.clockwise") }
                            .help("Scan Again")
                        Button(action: openFolder) { Label("Open Folder…", systemImage: "folder") }
                            .help("Open Folder…")
                    }
                }
            }
        }
        .focusedSceneValue(\.scanActions, menuActions)
        .fileImporter(isPresented: $showsFolderPicker, allowedContentTypes: [.folder]) { result in
            switch result {
            case .success(let folder): startScan(folder)
            case .failure(let error): model.pickerFailed(error)
            }
        }
        .sheet(isPresented: $showsSkips) {
            SkipDetailsView(report: model.report)
        }
        .sheet(isPresented: $showsDiagnostics) {
            DiagnosticReportView(code: model.diagnosticCode)
        }
        .sheet(isPresented: $showsOverview) {
            ScanOverviewView(
                folders: model.largestFolders, progress: model.report.progress,
                previous: model.previousScan, reveal: reveal)
        }
        .sheet(isPresented: $showsDuplicates) {
            if let folder = model.folder {
                DuplicateReviewView(folder: folder, reveal: reveal)
            }
        }
        .sheet(isPresented: $showsAppData) {
            if let folder = model.folder {
                AppDataReviewView(folder: folder, home: Self.home, reveal: reveal)
            }
        }
        .sheet(isPresented: $showsHistory) {
            ScanHistoryView(model: model)
        }
        .onChange(of: model.searchText) { _, _ in selection = nil }
        .task {
            if let initialFolder, model.folder == nil { startScan(initialFolder) }
        }
        .onDisappear(perform: model.cancel)
    }

    private var menuActions: ScanMenuActions {
        let isScanning = if case .scanning = model.phase { true } else { false }
        let hasResults = if case .failed = model.phase { false } else { !model.report.entries.isEmpty }
        return ScanMenuActions(
            canOpen: !isScanning,
            canRescan: !isScanning && model.folder != nil,
            canFind: hasResults,
            canReveal: hasResults && selection != nil,
            open: { openFolder() },
            rescan: { rescan() },
            find: { focusSearch() },
            reveal: { if let selection { reveal(selection) } },
            diagnostics: { showsDiagnostics = true },
            history: {
                model.refreshHistory()
                showsHistory = true
            }
        )
    }

    private var reportContent: some View {
        let flags: (scanning: Bool, cancelling: Bool, cancelled: Bool)
        switch model.phase {
        case .scanning(let cancelling): flags = (true, cancelling, false)
        case .cancelled: flags = (false, false, true)
        default: flags = (false, false, false)
        }
        return reportView(scanning: flags.scanning, cancelling: flags.cancelling, cancelled: flags.cancelled)
    }

    private func reportView(scanning: Bool = false, cancelling: Bool = false, cancelled: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScanSummaryView(
                folder: model.folder,
                progress: model.report.progress,
                scanning: scanning,
                cancelling: cancelling,
                cancelled: cancelled,
                showSkips: { showsSkips = true }
            )
            Divider()
            if !scanning {
                HStack {
                    if case .finished = model.phase {
                        Button("Space Overview") { showsOverview = true }
                        Button("Find Duplicates…") { showsDuplicates = true }
                    }
                    Button("Review App Data…") { showsAppData = true }
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                Divider()
            }
            if !model.report.entries.isEmpty {
                resultControls(scanning: scanning)
                Divider()
                results
            } else if scanning {
                Spacer()
            } else if cancelled {
                emptyResult("No Results Collected", symbol: "stop.circle")
            } else if model.report.progress.skipCount > 0 {
                emptyResult("No Accessible Items", symbol: "exclamationmark.triangle")
            } else {
                emptyResult("This Folder Is Empty", symbol: "folder")
            }
        }
    }

    private func resultControls(scanning: Bool) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                TextField(
                    "Find by Name",
                    text: Binding(get: { model.searchText }, set: { model.setSearchText($0) })
                )
                .textFieldStyle(.plain)
                .focused($searchFocused)
                .onSubmit {
                    if let first = model.visibleEntries.first { selection = first.id }
                }
                if !model.searchText.isEmpty {
                    Button {
                        model.setSearchText("")
                        focusSearch()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Clear Search")
                    .help("Clear Search")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(width: 240)
            .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(searchFocused ? Color.accentColor : Color(nsColor: .separatorColor))
            }

            Spacer()
            if model.isSearching || model.isSorting {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Updating Results")
            }
            if !scanning {
                Picker(
                    "Sort",
                    selection: Binding(get: { model.sortOrder }, set: { model.setSortOrder($0) })
                ) {
                    ForEach(FolderScanModel.SortOrder.allCases, id: \.self) { order in
                        Text(order.title).tag(order)
                    }
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private var results: some View {
        let entry = selection.flatMap { id in model.report.entries.first { $0.id == id } }
        let assessment: CleanupAssessment?
        if let entry, let folder = model.folder {
            let reportComplete =
                if case .finished = model.phase { model.report.progress.incompleteCount == 0 } else { false }
            assessment = CleanupPolicy.assess(
                entry, within: folder, home: Self.home, evidence: .init(reportComplete: reportComplete))
        } else {
            assessment = nil
        }

        return HSplitView {
            Group {
                if model.visibleEntries.isEmpty {
                    if model.isSearching {
                        emptyResult("Searching…", symbol: "magnifyingglass")
                    } else {
                        emptyResult("No Matching Items", symbol: "magnifyingglass")
                    }
                } else {
                    ScanResultsTable(entries: model.visibleEntries, selection: $selection, reveal: reveal)
                }
            }
            .frame(minWidth: 570, maxWidth: .infinity, maxHeight: .infinity)

            ScanDetailsView(entry: entry, assessment: assessment, reveal: reveal)
                .frame(minWidth: 240, idealWidth: 275, maxWidth: 340, maxHeight: .infinity)
        }
    }

    private func emptyResult(_ title: LocalizedStringResource, symbol: String) -> some View {
        ContentUnavailableView {
            Label {
                Text(title)
            } icon: {
                Image(systemName: symbol)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func openFolder() { showsFolderPicker = true }

    private func focusSearch() { searchFocused = true }

    private func rescan() {
        if let folder = model.folder { startScan(folder) }
    }

    private func startScan(_ folder: URL) {
        selection = nil
        searchFocused = false
        model.start(folder)
    }

    private func reveal(_ item: URL) {
        guard let folder = model.folder else { return }
        let hasAccess = folder.startAccessingSecurityScopedResource()
        defer { if hasAccess { folder.stopAccessingSecurityScopedResource() } }
        NSWorkspace.shared.activateFileViewerSelecting([item])
    }
}
