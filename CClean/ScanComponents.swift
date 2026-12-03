import SwiftUI

struct ScanWelcomeView: View {
    let pickFolder: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "folder")
                .font(.system(size: 43, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(width: 90, height: 90)
                .background(Color.accentColor.opacity(0.13), in: .rect(cornerRadius: 24))
                .accessibilityHidden(true)

            VStack(spacing: 9) {
                Text("See What Takes Up Space")
                    .font(.system(.largeTitle, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Choose a folder to see the sizes of its files and subfolders.")
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)

            Button("Choose Folder…", action: pickFolder)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)

            Label("Scans run locally with read-only access.", systemImage: "lock")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ScanSummaryView: View {
    @Environment(\.locale) private var locale

    let folder: URL?
    let progress: ScanReport.Progress
    let scanning: Bool
    let cancelling: Bool
    let cancelled: Bool
    let showSkips: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: folder?.lastPathComponent ?? "/")
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                        .lineLimit(1)
                    if let folder {
                        Text(verbatim: folder.path(percentEncoded: false))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
                Spacer(minLength: 4)
                metric("Logical Size", progress.totalBytes.formatted(.byteCount(style: .file).locale(locale)))
                metric("Files Counted", progress.fileCount.formatted(.number.locale(locale)))
                if progress.skipCount > 0 {
                    Button(action: showSkips) {
                        Label("Skipped: \(progress.skipCount)", systemImage: "info.circle")
                    }
                    .fixedSize()
                    .padding(.top, 6)
                }
            }

            if scanning {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel("Scan Progress")
                    if cancelling {
                        Text("Stopping Scan…")
                    } else {
                        Text("Scanning…")
                        if let currentItem = progress.currentItem {
                            Text(verbatim: currentItem)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            }

            if cancelled {
                Label("Scan stopped. The report shows the results collected so far.", systemImage: "stop.circle")
                    .foregroundStyle(.secondary)
            } else if progress.incompleteCount > 0 {
                Label(
                    "Some items could not be counted. See skipped items for details.",
                    systemImage: "exclamationmark.triangle"
                )
                .foregroundStyle(.secondary)
            }

            if progress.repeatedHardLinks > 0 {
                Text("Each hard link counts as a separate path. Logical size may exceed disk usage.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metric(_ title: LocalizedStringResource, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .font(.title3.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct ScanResultsTable: View {
    @Environment(\.locale) private var locale

    let entries: [ScanReport.Entry]
    @Binding var selection: URL?
    let reveal: (URL) -> Void

    var body: some View {
        Table(entries, selection: $selection) {
            TableColumn("Name", value: \.name)
                .width(min: 140, ideal: 230)
            TableColumn("Type") { entry in
                Text(entry.category.title)
            }
            .width(92)
            TableColumn("Size") { entry in
                Text(verbatim: entry.bytes?.formatted(.byteCount(style: .file).locale(locale)) ?? "—")
                    .monospacedDigit()
            }
            .width(81)
            TableColumn("Status") { entry in
                Text(entry.status.title)
                    .help(Text(entry.status.title))
            }
            .width(min: 155, ideal: 175)
        }
        .alternatingRowBackgrounds(.disabled)
        .accessibilityLabel("Scan Results")
        .contextMenu(forSelectionType: URL.self) { ids in
            if let item = ids.first {
                Button("Show in Finder") { reveal(item) }
            }
        }
    }
}

struct ScanDetailsView: View {
    @Environment(\.locale) private var locale

    let entry: ScanReport.Entry?
    let assessment: CleanupAssessment?
    let reveal: (URL) -> Void

    var body: some View {
        Group {
            if let entry {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Label {
                            Text(verbatim: entry.name)
                                .lineLimit(2)
                                .textSelection(.enabled)
                        } icon: {
                            Image(systemName: entry.category.symbol)
                                .foregroundStyle(Color.accentColor)
                        }
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)

                        Divider()
                        detail("Type", value: Text(entry.category.title))
                        detail(
                            "Logical Size",
                            value: Text(
                                verbatim: entry.bytes?.formatted(.byteCount(style: .file).locale(locale)) ?? "—"))
                        detail("Location", value: Text(verbatim: entry.url.path(percentEncoded: false)))
                        detail("Status", value: Text(entry.status.title))

                        switch entry.status {
                        case .counted:
                            Text("Included in the size report. The scan only reads file information.")
                        case .partial:
                            Label(
                                "Some items inside this folder could not be counted.",
                                systemImage: "exclamationmark.triangle")
                        case .skipped(let reason):
                            Label {
                                Text(reason.explanation)
                            } icon: {
                                Image(systemName: "info.circle")
                            }
                        }

                        if let assessment {
                            Divider()
                            CleanupAssessmentView(assessment: assessment)
                        }

                        Button {
                            reveal(entry.url)
                        } label: {
                            Label("Show in Finder", systemImage: "arrow.up.forward.app")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                }
            } else {
                ContentUnavailableView(
                    "Select an Item",
                    systemImage: "sidebar.right",
                    description: Text("See its location, size, and scan status.")
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func detail(_ name: LocalizedStringResource, value: Text) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name)
                .font(.caption)
                .foregroundStyle(.secondary)
            value.textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

struct CleanupAssessmentView: View {
    let assessment: CleanupAssessment

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                Text(assessment.status.title).fontWeight(.semibold)
            } icon: {
                Image(systemName: assessment.status.symbol)
            }
            Text(assessment.explanation)
                .foregroundStyle(.secondary)
            if let context = assessment.additionalContext {
                Text(context)
                    .foregroundStyle(.secondary)
            }
            if let recoveryCost = assessment.recoveryCost {
                Text(recoveryCost)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct SkipDetailsView: View {
    @Environment(\.dismiss) private var dismiss
    let report: ScanReport

    var body: some View {
        let progress = report.progress
        let examples = report.skippedItems

        VStack(alignment: .leading, spacing: 12) {
            Text("Skipped Items")
                .font(.title2.bold())
                .accessibilityAddTraits(.isHeader)

            Grid(alignment: .leading) {
                ForEach(ScanReport.SkipReason.allCases, id: \.self) { reason in
                    if let count = progress.skips[reason] {
                        GridRow {
                            Text(reason.title)
                            Text(count, format: .number)
                                .monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }

            if !examples.isEmpty {
                if progress.skipCount > examples.count {
                    Text("Showing the first \(examples.count) of \(progress.skipCount).")
                        .foregroundStyle(.secondary)
                }
                List(Array(examples.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.reason.title)
                        Text(verbatim: item.url.path(percentEncoded: false))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .frame(minHeight: 180)
            }
            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(minWidth: 520, idealHeight: 460)
    }
}

struct DiagnosticReportView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false
    let code: FolderScanModel.DiagnosticCode?

    private var report: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return """
            DirPrism \(version) (\(build))
            macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)
            Diagnostic code: \(code?.rawValue ?? "none")
            """
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Diagnostic Report").font(.title2.bold())
            Text("Review the details before sharing them. Copying does not send anything.")
                .foregroundStyle(.secondary)
            Text(verbatim: report)
                .monospaced()
                .accessibilityIdentifier("diagnostic-report")
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 8))
            HStack {
                if copied { Text("Copied").foregroundStyle(.secondary) }
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Copy Report") {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(report, forType: .string)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}

struct ScanOverviewView: View {
    @Environment(\.dismiss) private var dismiss
    let folders: [ScanReport.Entry]
    let progress: ScanReport.Progress
    let previous: ScanReport.Snapshot?
    let reveal: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Largest Folders").font(.title2.bold())
            if folders.isEmpty {
                Text("No folders were counted.").foregroundStyle(.secondary)
            }
            ForEach(folders) { folder in
                HStack {
                    Button(folder.name) { reveal(folder.url) }
                        .buttonStyle(.link)
                        .lineLimit(1)
                    Spacer()
                    if let bytes = folder.bytes {
                        Text(bytes.formatted(.byteCount(style: .file))).monospacedDigit()
                    }
                    if case .partial = folder.status {
                        Text("Partially Counted").foregroundStyle(.secondary)
                    }
                }
            }

            Divider()
            Text("Change Since the Previous Scan").font(.headline)
            if let previous, progress.incompleteCount == 0 {
                let difference = progress.totalBytes - previous.totalBytes
                let size = abs(difference).formatted(.byteCount(style: .file))
                if difference > 0 {
                    Text("Logical size increased by \(size).")
                } else if difference < 0 {
                    Text("Logical size decreased by \(size).")
                } else {
                    Text("Logical size did not change.")
                }
                Text(previous.date, format: .dateTime.day().month().hour().minute())
                    .foregroundStyle(.secondary)
            } else {
                Text("Comparison requires two complete scans of this folder.")
                    .foregroundStyle(.secondary)
            }

            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(24)
        .frame(minWidth: 470)
    }
}

struct DuplicateReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var report: ScanReport.DuplicateReport?
    @State private var failure: String?
    let folder: URL
    let reveal: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Duplicate Files").font(.title2.bold())
            Text("DirPrism compares file contents. Review the locations in Finder before deciding what to keep.")
                .foregroundStyle(.secondary)
            if let report {
                Text("Hard-link paths skipped: \(report.hardLinks). Cloud items skipped: \(report.cloudItems).")
                if report.unreadableItems > 0 {
                    Text("Items that could not be verified: \(report.unreadableItems).")
                        .foregroundStyle(.secondary)
                }
                if report.groups.isEmpty {
                    Text("No matching contents found.")
                } else {
                    List {
                        ForEach(report.groups.indices, id: \.self) { index in
                            let group = report.groups[index]
                            Section {
                                ForEach(group.files, id: \.self) { url in
                                    Button(url.path(percentEncoded: false)) { reveal(url) }
                                        .buttonStyle(.link)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            } header: {
                                Text(
                                    "\(group.files.count) files · \(group.size.formatted(.byteCount(style: .file))) each"
                                )
                            }
                        }
                    }
                    .frame(minHeight: 250)
                }
            } else if let failure {
                Text(verbatim: failure)
            } else {
                ProgressView("Checking File Contents…")
            }
            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(24)
        .frame(width: 590)
        .task {
            do {
                report = try await FolderScanner().findDuplicates(in: folder)
            } catch is CancellationError {
                return
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

struct AppDataReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var identifierText = ""
    @State private var result: AppDataReview?
    @State private var availableApp = false
    @State private var failure: String?
    @State private var work: Task<Void, Never>?
    let folder: URL
    let home: URL?
    let reveal: (URL) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review App Data").font(.title2.bold())
            if AppDataReview.locations(in: folder, home: home).isEmpty {
                Text(
                    "Choose your Library folder or one of its app-data folders in the main window, then open this review again."
                )
                Text("In the folder picker, press ⇧⌘G and enter ~/Library.")
                    .foregroundStyle(.secondary)
            } else {
                Text("Enter the app identifier, for example com.example.App. Matches may belong to apps you still use.")
                    .foregroundStyle(.secondary)
                HStack {
                    TextField("App Identifier", text: $identifierText)
                        .onChange(of: identifierText) { _, _ in
                            result = nil
                            failure = nil
                        }
                        .onSubmit(search)
                    Button("Check App Data", action: search)
                        .disabled(AppDataReview.identifier(from: identifierText) == nil)
                }
                .disabled(work != nil)

                if work != nil {
                    ProgressView("Checking App Data…")
                } else if let result {
                    Text(
                        availableApp
                            ? "macOS found an available app with this identifier."
                            : "macOS found no available app with this identifier. It may still exist elsewhere."
                    )
                    .fontWeight(.medium)
                    if !result.inaccessibleLocations.isEmpty {
                        Text("Locations with items that could not be verified:")
                            .foregroundStyle(.secondary)
                        ForEach(result.inaccessibleLocations, id: \.self) { Text($0.title).font(.caption) }
                    }
                    if result.items.isEmpty {
                        Text("No matching entries in the locations checked.")
                    } else {
                        List(result.items) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.location.title).fontWeight(.medium)
                                Button(item.url.path(percentEncoded: false)) { reveal(item.url) }
                                    .buttonStyle(.link)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(item.location.clue).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 3)
                        }
                        .frame(minHeight: 220)
                    }
                } else if let failure {
                    Text(verbatim: failure)
                }
            }

            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(24)
        .frame(width: 590)
        .onDisappear { work?.cancel() }
    }

    private func search() {
        guard work == nil, let identifier = AppDataReview.identifier(from: identifierText) else { return }
        result = nil
        failure = nil
        availableApp = !NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier).isEmpty
        work = Task {
            defer { work = nil }
            do {
                result = try await FolderScanner().reviewAppData(in: folder, home: home, identifier: identifier)
            } catch is CancellationError {
                return
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

struct ScanHistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsClear = false
    let model: FolderScanModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Scan History").font(.title2.bold())
            Toggle(
                "Save Scan History on This Mac",
                isOn: Binding(get: { model.history.enabled }, set: { model.setKeepsHistory($0) })
            )
            Text("Keep the last 25 complete scans. Each record contains the folder name, time, size, and file count.")
                .foregroundStyle(.secondary)
            if let error = model.historyError {
                Label {
                    Text(verbatim: error)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
            }

            if model.history.records.isEmpty {
                Text("No saved scans.").foregroundStyle(.secondary)
            } else {
                List(model.history.records) { record in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: record.folderName).lineLimit(1)
                            Text(record.snapshot.date, format: .dateTime.year().month().day().hour().minute())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(record.snapshot.totalBytes.formatted(.byteCount(style: .file)))
                            .monospacedDigit()
                        Text("Files: \(record.snapshot.fileCount)")
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 240)
            }

            HStack {
                Button("Clear Scan History…") { confirmsClear = true }
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 520)
        .confirmationDialog("Clear Scan History?", isPresented: $confirmsClear, titleVisibility: .visible) {
            Button("Clear Scan History", role: .destructive) { model.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears saved scans and the comparison for this session. Your files stay in place.")
        }
    }
}
