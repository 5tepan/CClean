#if DEBUG
    import AppKit
    import SwiftUI

    @MainActor
    struct CleanupLabView: View {
        private let lab = CleanupLab()
        @State private var samples: [CleanupLab.Sample] = []
        @State private var selection: Set<UUID> = []
        @State private var excluded: Set<UUID> = []
        @State private var plan: CleanupLab.Plan?
        @State private var records: [CleanupLab.Record] = []
        @State private var work: Task<Void, Never>?
        @State private var transferring = false
        @State private var stopping = false
        @State private var error: String?

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                Text("Trash Lab").font(.title.bold())
                Text("Only disposable files created by this lab can be moved. Your scanned folders are read-only.")
                    .foregroundStyle(.secondary)

                HStack {
                    Button("Create Disposable Samples") { load(newSamples: true) }
                    Button("Show Sample Folder") { NSWorkspace.shared.open(lab.samplesFolder) }
                }
                .disabled(work != nil)

                if let error {
                    Label {
                        Text(verbatim: error)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                }

                List(samples) { sample in
                    HStack {
                        Toggle(
                            isOn: Binding(
                                get: { selection.contains(sample.id) },
                                set: { selected in
                                    if selected { selection.insert(sample.id) } else { selection.remove(sample.id) }
                                }
                            )
                        ) {
                            Text(verbatim: sample.name)
                        }
                        .toggleStyle(.checkbox)
                        .disabled(excluded.contains(sample.id))
                        Spacer()
                        if excluded.contains(sample.id) {
                            Button("Allow in Cleanup") { setExcluded(sample, to: false) }
                        } else {
                            Button("Exclude from Cleanup") { setExcluded(sample, to: true) }
                        }
                    }
                }
                .frame(minHeight: 75, idealHeight: 100, maxHeight: 125)
                .disabled(work != nil)

                HStack {
                    if transferring {
                        if stopping {
                            Text("Stopping…")
                        } else {
                            Button("Stop Transfer") {
                                stopping = true
                                work?.cancel()
                            }
                        }
                    }
                    Spacer()
                    Button("Review Selection", action: prepare)
                        .buttonStyle(.borderedProminent)
                        .disabled(selection.isEmpty || work != nil)
                }

                Divider()
                Text("Transfer History").font(.headline)
                if records.isEmpty {
                    Text("No transfer attempts yet.").foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                } else {
                    List(records) { record in
                        Section {
                            ForEach(record.items) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.state.title).fontWeight(.semibold)
                                    Text(verbatim: item.sample.name).textSelection(.enabled)
                                    if let reason = item.reason {
                                        Text(reason.title).foregroundStyle(.secondary)
                                    }
                                    if let destination = item.trashURL, item.state == .moved {
                                        Button("Show in Trash") {
                                            NSWorkspace.shared.activateFileViewerSelecting([destination])
                                        }
                                    }
                                }
                                .padding(.vertical, 3)
                            }
                        } header: {
                            Text(record.started, format: .dateTime.year().month().day().hour().minute().second())
                        }
                    }
                }

                Link(
                    "Restore an Item with Finder",
                    destination: URL(string: "https://support.apple.com/guide/mac-help/mchlp1093/mac")!)
                Text("Restore files from Trash to the sample folder shown above.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(22)
            .sheet(item: $plan) { plan in
                review(plan)
            }
            .onAppear { load(newSamples: false) }
            .onDisappear { work?.cancel() }
        }

        private func review(_ plan: CleanupLab.Plan) -> some View {
            VStack(alignment: .leading, spacing: 14) {
                Text("Review Items for Trash").font(.title2.bold())
                Text("The lab will recheck each sample before moving it.")
                Text(verbatim: lab.samplesFolder.path(percentEncoded: false))
                    .font(.caption)
                    .textSelection(.enabled)
                ForEach(plan.items) { item in
                    Text(verbatim: item.name)
                }
                HStack {
                    Spacer()
                    Button("Back") { self.plan = nil }
                        .keyboardShortcut(.cancelAction)
                    Button("Move to Trash", role: .destructive) { execute(plan) }
                }
            }
            .padding(24)
            .frame(minWidth: 450)
        }

        private func load(newSamples: Bool) {
            guard work == nil else { return }
            error = nil
            work = Task {
                defer { work = nil }
                do {
                    records = try await lab.history()
                    excluded = try await lab.exclusions()
                    if newSamples {
                        let created = try await lab.makeSamples()
                        samples.append(contentsOf: created)
                    }
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }

        private func prepare() {
            guard work == nil else { return }
            error = nil
            work = Task {
                defer { work = nil }
                do {
                    plan = try await lab.prepare(selection: selection, from: samples)
                } catch {
                    self.error = error.localizedDescription
                    if let current = try? await lab.exclusions() {
                        excluded = current
                        selection.subtract(current)
                    }
                }
            }
        }

        private func setExcluded(_ sample: CleanupLab.Sample, to value: Bool) {
            guard work == nil else { return }
            error = nil
            work = Task {
                defer { work = nil }
                do {
                    excluded = try await lab.setExcluded(sample, to: value)
                    selection.subtract(excluded)
                } catch {
                    self.error = error.localizedDescription
                }
            }
        }

        private func execute(_ confirmed: CleanupLab.Plan) {
            guard work == nil else { return }
            plan = nil
            selection = []
            error = nil
            transferring = true
            stopping = false
            work = Task {
                defer {
                    work = nil
                    transferring = false
                    stopping = false
                }
                do {
                    let record = try await lab.execute(confirmed)
                    records.insert(record, at: 0)
                } catch {
                    self.error = error.localizedDescription
                    if let recovered = try? await lab.history() { records = recovered }
                }
                if let refreshed = try? await lab.refresh(samples) {
                    samples = refreshed
                } else {
                    samples = []
                }
            }
        }
    }
#endif
