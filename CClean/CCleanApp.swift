import SwiftUI

@main
struct CCleanApp: App {
    var body: some Scene {
        Window("DirPrism", id: "main") {
            analyzer
                .frame(minWidth: 850, minHeight: 510)
        }
        .defaultSize(width: 980, height: 640)
        .windowToolbarStyle(.unified)
        .commands { ScanMenu() }

        #if DEBUG
            Window("Cleanup Demo", id: "cleanup-demo") {
                CleanupDemoView()
                    .frame(minWidth: 660, minHeight: 510)
            }
            .defaultSize(width: 680, height: 530)
            .commandsRemoved()

            Window("Trash Lab", id: "trash-lab") {
                CleanupLabView()
                    .frame(minWidth: 690, minHeight: 565)
            }
            .defaultSize(width: 710, height: 610)
            .commandsRemoved()

        #endif
    }

    @ViewBuilder private var analyzer: some View {
        #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--qa-partial-report") {
                ScanView(scanner: PartialReportFixture(), initialFolder: PartialReportFixture.folder)
            } else {
                ScanView(scanner: FolderScanner())
            }
        #else
            ScanView(scanner: FolderScanner())
        #endif
    }
}

#if DEBUG
    private struct PartialReportFixture: FolderScanning {
        static let folder = URL(filePath: "/cclean-ui-fixture")

        func scan(_ folder: URL) -> AsyncThrowingStream<ScanReport.Batch, any Error> {
            let file = folder.appending(path: "Proof.txt")
            let denied = folder.appending(path: "Denied")
            return AsyncThrowingStream { stream in
                stream.yield(
                    .init(
                        entries: [.init(url: file, category: .file, bytes: 10, status: .counted)],
                        progress: .init(totalBytes: 10, fileCount: 1, skips: [.accessDenied: 1]),
                        skippedItems: [.init(url: denied, reason: .accessDenied)]
                    ))
                stream.finish()
            }
        }
    }
#endif

struct ScanMenuActions {
    let canOpen: Bool
    let canRescan: Bool
    let canFind: Bool
    let canReveal: Bool
    let open: @MainActor () -> Void
    let rescan: @MainActor () -> Void
    let find: @MainActor () -> Void
    let reveal: @MainActor () -> Void
    let diagnostics: @MainActor () -> Void
    let history: @MainActor () -> Void
}

private struct ScanMenuKey: FocusedValueKey {
    typealias Value = ScanMenuActions
}

extension FocusedValues {
    var scanActions: ScanMenuActions? {
        get { self[ScanMenuKey.self] }
        set { self[ScanMenuKey.self] = newValue }
    }
}

@MainActor
private struct ScanMenu: Commands {
    @FocusedValue(\.scanActions) private var actions
    @Environment(\.openURL) private var openURL
    #if DEBUG
        @Environment(\.openWindow) private var openWindow
    #endif

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Folder…") { actions?.open() }
                .keyboardShortcut("o")
                .disabled(actions?.canOpen != true)
            Button("Scan Again") { actions?.rescan() }
                .keyboardShortcut("r")
                .disabled(actions?.canRescan != true)
        }
        CommandGroup(after: .pasteboard) {
            Button("Find by Name") { actions?.find() }
                .keyboardShortcut("f")
                .disabled(actions?.canFind != true)
            Button("Show in Finder") { actions?.reveal() }
                .keyboardShortcut("j", modifiers: [.command, .shift])
                .disabled(actions?.canReveal != true)
        }
        CommandGroup(after: .help) {
            Button("Scan History…") { actions?.history() }
                .disabled(actions == nil)
            Button("Preview Diagnostic Report…") { actions?.diagnostics() }
                .disabled(actions == nil)
            Button("Check for Updates on GitHub…") {
                openURL(URL(string: "https://github.com/5tepan/CClean/releases")!)
            }
        }
        #if DEBUG
            CommandGroup(after: .help) {
                Button("Open Cleanup Demo…") { openWindow(id: "cleanup-demo") }
                Button("Open Trash Lab…") { openWindow(id: "trash-lab") }
            }
        #endif
    }
}
