#if DEBUG
    import SwiftUI

    struct CleanupDemoView: View {
        private static let candidates = [
            CleanupExample(
                name: "Atlas / Build",
                path: "/Users/demo/Library/Developer/Xcode/DerivedData/Atlas-demo/Build",
                bytes: 860_000_000,
                warning: "Xcode will rebuild this cache. The next build may take longer."
            ),
            CleanupExample(
                name: "Maple / Index",
                path: "/Users/demo/Library/Developer/Xcode/DerivedData/Maple-demo/Index.noindex",
                bytes: 230_000_000,
                warning: "Xcode will recreate the index. Search and completion may be limited while it works."
            ),
        ]

        @State private var selected: Set<String> = []
        @State private var keyboardChoice: String?
        @State private var showsReview = false
        @State private var didSimulate = false

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                Text("Cleanup Demo")
                    .font(.largeTitle.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Practice with sample items. This demo leaves all files on your Mac in place.")
                    .foregroundStyle(.secondary)

                List(Self.candidates, selection: $keyboardChoice) { candidate in
                    VStack(alignment: .leading, spacing: 7) {
                        Toggle(isOn: selectedBinding(for: candidate.id)) {
                            Text(verbatim: candidate.name).fontWeight(.semibold)
                        }
                        .toggleStyle(.checkbox)
                        Text(verbatim: candidate.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 6)
                }
                .onKeyPress(.space) {
                    guard let keyboardChoice else { return .ignored }
                    selectedBinding(for: keyboardChoice).wrappedValue.toggle()
                    return .handled
                }

                HStack {
                    if didSimulate {
                        Label("Demo complete", systemImage: "checkmark.circle")
                    }
                    Spacer()
                    Button("Review Selection") { showsReview = true }
                        .buttonStyle(.borderedProminent)
                        .disabled(selected.isEmpty)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
            .sheet(isPresented: $showsReview) {
                CleanupReviewView(items: Self.candidates.filter { selected.contains($0.id) }) {
                    showsReview = false
                    selected = []
                    didSimulate = true
                }
            }
        }

        private func selectedBinding(for id: String) -> Binding<Bool> {
            Binding {
                selected.contains(id)
            } set: { value in
                if value { selected.insert(id) } else { selected.remove(id) }
                didSimulate = false
            }
        }
    }

    private struct CleanupExample: Identifiable {
        var id: String { path }
        let name: String
        let path: String
        let bytes: Int64
        let warning: LocalizedStringResource
    }

    private struct CleanupReviewView: View {
        @Environment(\.locale) private var locale
        @Environment(\.dismiss) private var dismiss
        let items: [CleanupExample]
        let simulate: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                Text("Review Items for Trash")
                    .font(.title.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 20) {
                    LabeledContent("Selected Items") { Text(items.count, format: .number) }
                    LabeledContent("Total Logical Size") {
                        Text(
                            verbatim: items.reduce(0) { $0 + $1.bytes }.formatted(
                                .byteCount(style: .file).locale(locale)))
                    }
                }

                List(items) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: item.name).fontWeight(.semibold)
                        Text(verbatim: item.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        Label {
                            Text(item.warning)
                        } icon: {
                            Image(systemName: "exclamationmark.triangle")
                        }
                    }
                    .padding(.vertical, 8)
                }

                Label(
                    "To restore an item, open Trash in Finder and move it back to its original folder.",
                    systemImage: "arrow.uturn.backward"
                )
                .fixedSize(horizontal: false, vertical: true)
                Text("Sample items only. Nothing moves to Trash in this demo.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                HStack {
                    Spacer()
                    Button("Back") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                    Button("Move to Trash", role: .destructive, action: simulate)
                        .disabled(items.isEmpty)
                }
            }
            .padding(24)
            .frame(width: 660, height: 465)
        }
    }

    #Preview("First Launch") {
        ScanWelcomeView(pickFolder: {})
            .frame(width: 950, height: 620)
    }

    #Preview("Scan Results") {
        let root = URL(filePath: "/Users/demo/Library/Caches", directoryHint: .isDirectory)
        let selected = ScanReport.Entry(
            url: root.appending(path: "ExampleCache"),
            category: .folder,
            bytes: 560_000_000,
            status: .partial
        )
        VStack(spacing: 0) {
            ScanSummaryView(
                folder: root,
                progress: .init(totalBytes: 560_000_000, fileCount: 48, skips: [.accessDenied: 1]),
                scanning: false,
                cancelling: false,
                cancelled: false,
                showSkips: {}
            )
            Divider()
            HSplitView {
                ScanResultsTable(
                    entries: [selected],
                    selection: .constant(selected.id),
                    reveal: { _ in }
                )
                .frame(minWidth: 570)
                ScanDetailsView(entry: selected, reveal: { _ in })
                    .frame(minWidth: 240, idealWidth: 280)
            }
        }
        .frame(width: 980, height: 620)
    }

    #Preview("Cleanup Review") {
        CleanupReviewView(
            items: [
                CleanupExample(
                    name: "Atlas / Build",
                    path: "/Users/demo/Library/Developer/Xcode/DerivedData/Atlas-demo/Build",
                    bytes: 860_000_000,
                    warning: "Xcode will rebuild this cache. The next build may take longer."
                )
            ],
            simulate: {}
        )
    }
#endif
