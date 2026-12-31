import SwiftUI

/// Review project scratch space and deliberately remove selected disposable files.
struct TemporaryStorageView: View {
    @Environment(Workspace.self) private var ws
    @Environment(\.dismiss) private var dismiss
    let project: Project
    @State private var scanResult: Result<TemporaryStorage.Inventory, Error>?
    @State private var selectedPaths: Set<String> = []
    @State private var scanning = false
    @State private var confirming = false
    @State private var results: [String] = []

    private var inventory: TemporaryStorage.Inventory? { try? scanResult?.get() }
    private var entries: [TemporaryStorage.Entry] { inventory?.entries ?? [] }
    private var selected: [TemporaryStorage.Entry] { entries.filter { selectedPaths.contains($0.path) } }
    private var selectedBytes: Int64 { selected.compactMap(\.bytes).reduce(0, +) }
    private var canClean: Bool { ws.selected == project.id && ws.canCleanTemporaryFiles && !scanning }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Temporary files").font(.title2.weight(.semibold))
                    Text(project.name).foregroundStyle(.secondary)
                }
                Spacer()
                Button { Task { await refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .disabled(scanning || ws.cleaningTemporaryFiles)
            }
            HStack(spacing: 18) {
                usage("Project temporary files", value: inventory.map { TemporaryStorage.size($0.bytes) } ?? (scanResult == nil ? "Measuring…" : "Unavailable"))
                Divider().frame(height: 36)
                usage("Free disk space", value: inventory.map { TemporaryStorage.size($0.freeBytes) } ?? (scanResult == nil ? "Measuring…" : "Unavailable"))
                Spacer()
            }
            Text("Completed runs automatically remove their managed scratch folders when idle. Older name-matched files may belong to another task. Review them before selecting them for cleanup.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !canClean && !scanning && !ws.cleaningTemporaryFiles {
                Label("Cleanup is available when development and history reconciliation are idle.", systemImage: "lock")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if case .failure(let error) = scanResult {
                ContentUnavailableView("Couldn’t scan temporary files", systemImage: "exclamationmark.triangle",
                                       description: Text("\(error.localizedDescription) Use Refresh to try again."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if scanResult == nil {
                ProgressView("Measuring disk usage…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                ContentUnavailableView("No temporary files found", systemImage: "internaldrive", description: Text("Managed scratch folders and older files matching this project appear here."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text("\(entries.count) items").font(.caption.weight(.medium))
                    Spacer()
                    Button("Select managed") { selectedPaths = Set(entries.filter(\.managed).map(\.path)) }
                    Button("Select all") { selectedPaths = Set(entries.map(\.path)) }
                    Button("Clear") { selectedPaths.removeAll() }
                }.buttonStyle(.borderless).font(.caption).disabled(ws.cleaningTemporaryFiles || scanning)
                List {
                    if entries.contains(where: \.managed) {
                        Section("Managed run folders") { ForEach(entries.filter(\.managed)) { row($0) } }
                    }
                    if entries.contains(where: { !$0.managed }) {
                        Section("Older name matches · review before cleanup") { ForEach(entries.filter { !$0.managed }) { row($0) } }
                    }
                }.listStyle(.inset).disabled(ws.cleaningTemporaryFiles)
            }
            if !results.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(results.enumerated()), id: \.offset) { _, result in
                            Text(result).font(.caption).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 100)
            }
            if entries.contains(where: { $0.bytes == nil }) {
                Text("Some sizes could not be measured; totals include measured items only.").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if ws.cleaningTemporaryFiles || scanning { ProgressView().controlSize(.small) }
                if inventory != nil {
                    Text("\(selected.count) selected · \(TemporaryStorage.size(selectedBytes))").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }.disabled(ws.cleaningTemporaryFiles)
                Button("Clean up…", role: .destructive) { confirming = true }
                    .disabled(!canClean || selected.isEmpty).buttonStyle(.bordered)
            }
        }
        .padding(20).frame(width: 650, height: 560)
        .task { await refresh() }
        .interactiveDismissDisabled(ws.cleaningTemporaryFiles)
        .alert("Permanently remove selected temporary files?", isPresented: $confirming) {
            Button("Cancel", role: .cancel) {}
            Button("Remove \(selected.count) items", role: .destructive) { Task { await cleanup() } }
        } message: {
            Text("Remove \(TemporaryStorage.size(selectedBytes)) from the selected paths in /private/tmp. Items with open process handles or changed identities will be skipped.")
        }
    }

    /// Display allocation and available capacity using consistent units.
    private func usage(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.monospacedDigit().weight(.medium))
        }
    }

    /// Present the candidate's actual path and permit independent inspection in Finder.
    private func row(_ entry: TemporaryStorage.Entry) -> some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { selectedPaths.contains(entry.path) }, set: { value in
                if value { selectedPaths.insert(entry.path) } else { selectedPaths.remove(entry.path) }
            })) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name).lineLimit(1).truncationMode(.middle)
                    Text(entry.modified, style: .relative).font(.caption).foregroundStyle(.secondary)
                }
            }.toggleStyle(.checkbox).help(entry.path)
            Spacer(minLength: 4)
            Text(TemporaryStorage.size(entry.bytes)).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: entry.path)]) } label: {
                Image(systemName: "folder")
            }.buttonStyle(.borderless).help("Show in Finder: \(entry.path)").accessibilityLabel("Show \(entry.name) in Finder")
        }.padding(.vertical, 3)
    }

    /// Measure disk usage outside the main actor and discard selections whose identity changed.
    private func refresh() async {
        guard !scanning else { return }
        scanning = true
        let id = project.id, root = project.root, name = project.name
        let previous = entries.filter { selectedPaths.contains($0.path) }
        scanResult = await Task.detached(priority: .utility) {
            try TemporaryStorage.scan(project: id, projectRoot: root, name: name)
        }.result
        selectedPaths = Set(entries.filter { entry in
            previous.contains { $0.path == entry.path && $0.device == entry.device && $0.inode == entry.inode }
        }.map(\.path))
        scanning = false
    }

    /// Clean only the selected snapshot and rescan for actual remaining usage.
    private func cleanup() async {
        let items = selected
        results = await ws.cleanTemporaryFiles(items, projectID: project.id)
        selectedPaths.removeAll()
        await refresh()
        if results.isEmpty { results = ["Selected temporary files removed."] }
    }
}
