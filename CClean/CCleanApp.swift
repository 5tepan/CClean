import SwiftUI

@main
struct CCleanApp: App {
    var body: some Scene {
        Window("CClean", id: "main") {
            ScanView(scanner: FolderScanner())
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
}

struct ScanMenuActions {
    let canOpen: Bool
    let canRescan: Bool
    let canFind: Bool
    let canReveal: Bool
    let open: @MainActor () -> Void
    let rescan: @MainActor () -> Void
    let find: @MainActor () -> Void
    let reveal: @MainActor () -> Void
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
        #if DEBUG
            CommandGroup(after: .help) {
                Button("Open Cleanup Demo…") { openWindow(id: "cleanup-demo") }
                Button("Open Trash Lab…") { openWindow(id: "trash-lab") }
            }
        #endif
    }
}
