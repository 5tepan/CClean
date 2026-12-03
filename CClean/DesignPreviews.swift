#if DEBUG
    import SwiftUI

    struct CleanupDemoView: View {
        private var reviewed: [CleanupExample] {
            CleanupExample.samples.filter { selected.contains($0.id) && $0.assessment.canReview }
        }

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

                List(CleanupExample.samples, selection: $keyboardChoice) { candidate in
                    VStack(alignment: .leading, spacing: 7) {
                        if candidate.assessment.canReview {
                            Toggle(isOn: selectedBinding(for: candidate.id)) {
                                Text(verbatim: candidate.name).fontWeight(.semibold)
                            }
                            .toggleStyle(.checkbox)
                        } else {
                            Text(verbatim: candidate.name).fontWeight(.semibold)
                        }
                        Text(verbatim: candidate.path)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                        CleanupAssessmentView(assessment: candidate.assessment)
                    }
                    .padding(.vertical, 6)
                }
                .onKeyPress(.space) {
                    guard let keyboardChoice,
                        CleanupExample.samples.contains(where: { $0.id == keyboardChoice && $0.assessment.canReview })
                    else { return .ignored }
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
                        .disabled(reviewed.isEmpty)
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(24)
            .sheet(isPresented: $showsReview) {
                CleanupReviewView(items: reviewed) {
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

    private struct CleanupExample: Identifiable, Sendable {
        static let build = CleanupExample(
            name: "Atlas / Build",
            relativePath: "Library/Developer/Xcode/DerivedData/Atlas-demo/Build",
            category: .folder,
            bytes: 860_000_000
        )

        static let samples = [
            build,
            CleanupExample(
                name: "Maple / Index",
                relativePath: "Library/Developer/Xcode/DerivedData/Maple-demo/Index.noindex",
                category: .folder,
                bytes: 230_000_000
            ),
            CleanupExample(
                name: "preview.tmp",
                relativePath: "Library/Caches/CCleanDemo/preview.tmp",
                category: .file,
                bytes: 8_000_000
            ),
            CleanupExample(
                name: "project-notes.txt",
                relativePath: "Documents/project-notes.txt",
                category: .file,
                bytes: 1_200
            ),
        ]

        private static let home = URL(filePath: "/Users/demo", directoryHint: .isDirectory)

        var id: String { path }
        let name: String
        let path: String
        let bytes: Int64
        let assessment: CleanupAssessment

        init(name: String, relativePath: String, category: ScanReport.Entry.Category, bytes: Int64) {
            let item = Self.home.appending(path: relativePath)
            self.name = name
            self.path = item.path(percentEncoded: false)
            self.bytes = bytes
            // The demo supplies synthetic facts and has no access to the paths it displays.
            assessment = CleanupPolicy.assessDemo(
                .init(url: item, category: category, bytes: bytes, status: .counted),
                within: Self.home,
                home: Self.home,
                evidence: .init(
                    reportComplete: true, writeAccessConfirmed: true, scope: .verifiedLocal,
                    identity: .unchanged, activity: .idle, ownershipConfirmed: true, contentsConfirmed: true
                )
            )
        }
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
                        CleanupAssessmentView(assessment: item.assessment)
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
                ScanDetailsView(
                    entry: selected,
                    assessment: CleanupPolicy.assess(
                        selected, within: root, home: nil, evidence: .init(reportComplete: false)),
                    reveal: { _ in }
                )
                .frame(minWidth: 240, idealWidth: 280)
            }
        }
        .frame(width: 980, height: 620)
    }

    #Preview("Cleanup Review") {
        CleanupReviewView(items: [CleanupExample.build], simulate: {})
    }
#endif
