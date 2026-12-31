// SPDX-License-Identifier: GPL-3.0-only
//
//  CleanerView.swift
//  Cleaner tools: per-app caches and the system Logs folder.
//

import SwiftUI

private func formatBytes(_ bytes: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}

struct SystemLogControls: View {
    @StateObject private var model = CleanerModel()
    @State private var confirmClean = false

    var body: some View {
        Section(L("System Logs")) {
            LabeledContent(L("Space used"), value: model.logsSizeText)
                .monospacedDigit()
            if model.busy {
                ProgressView(model.busyText)
            } else {
                Button(L("Scan Logs"), systemImage: "arrow.clockwise") { model.scanLogs() }
                Button(L("Clean Logs"), systemImage: "trash", role: .destructive) { confirmClean = true }
            }
        }
        .themedCard()
        .alert(L("Clean System Logs?"), isPresented: $confirmClean) {
            Button(L("Clean Logs"), role: .destructive) { model.cleanLogs() }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("This removes system diagnostic and crash logs from this device."))
        }
        .alert(L("System Logs"), isPresented: Binding(
            get: { model.message != nil }, set: { if !$0 { model.message = nil } }
        )) { Button(L("OK")) { model.message = nil } } message: { Text(model.message ?? "") }
    }
}

@MainActor
final class CleanerModel: ObservableObject {
    @Published var logsSize: Int64 = -1
    @Published var busy = false
    @Published var busyText = ""
    @Published var message: String?

    var logsSizeText: String {
        logsSize < 0 ? "—" : formatBytes(logsSize)
    }

    func scanLogs() {
        guard !busy else { return }
        busy = true; busyText = L("Scanning…")
        Task {
            let size = await Task.detached(priority: .userInitiated) { CleanerStore.logsSize() }.value
            logsSize = size; busy = false
        }
    }

    func cleanLogs() {
        guard !busy else { return }
        busy = true; busyText = L("Cleaning…")
        Task {
            let freed = await Task.detached(priority: .userInitiated) { CleanerStore.cleanLogs() }.value
            logsSize = 0; busy = false
            message = String(format: L("Freed %@."), ByteCountFormatter.string(fromByteCount: freed, countStyle: .file))
        }
    }
}

@MainActor
private final class AppCacheModel: ObservableObject {
    @Published private(set) var items: [AppCacheItem] = []
    @Published private(set) var busy = false
    @Published private(set) var scanning = false
    @Published private(set) var completed = 0
    @Published private(set) var total = 0
    @Published private(set) var folderName: String?
    @Published private(set) var lastScan: Date?
    @Published private(set) var unreadableCount = 0
    @Published var message: String?

    private var scanID = UUID()

    func scan() async {
        guard !busy else { return }
        begin(scanning: true)
        defer { busy = false; scanning = false }
        let id = UUID()
        scanID = id
        let worker = Task.detached(priority: .userInitiated) { [weak self] in
            try CleanerStore.scanAppCaches { completed, total in
                let interval = max(1, total / 100)
                guard completed == total || completed % interval == 0 else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.scanID == id, self.scanning, completed >= self.completed else { return }
                    self.completed = completed
                    self.total = total
                }
            }
        }
        let result = await withTaskCancellationHandler {
            await worker.result
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled else { return }
        switch result {
        case .success(let scan):
            items = scan.items
            unreadableCount = scan.unreadableCount
            lastScan = .now
        case .failure(let error):
            message = error.localizedDescription
        }
    }

    func clean(ids: Set<String>) async {
        guard !busy else { return }
        let targets = items.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }
        begin(scanning: false)
        defer { busy = false }
        total = targets.count

        var removedBytes: Int64 = 0
        var incomplete = 0
        var refreshed: [AppCacheItem] = []
        for item in targets {
            folderName = item.displayName
            let result = await Task.detached(priority: .userInitiated) {
                CleanerStore.cleanAppCache(item)
            }.value
            if let updated = result.updated { refreshed.append(updated) }
            if result.incomplete { incomplete += 1 }
            removedBytes += result.removedBytes
            completed += 1
        }
        items = CleanerStore.sortAppCaches(items.filter { !ids.contains($0.id) } + refreshed)
        let summary = String(format: L("Estimated cache data removed: %@."), formatBytes(removedBytes))
        message = incomplete == 0 ? summary : summary + "\n\n" +
            String(format: L("%d locations could not be fully cleared."), incomplete)
    }

    private func begin(scanning: Bool) {
        busy = true
        self.scanning = scanning
        completed = 0
        total = 0
        folderName = nil
    }
}

struct AppCachesView: View {
    @StateObject private var model = AppCacheModel()
    @Environment(\.samaeInterfaceSize) private var interfaceSize
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var query = ""
    @State private var category: CacheKind?
    @State private var selection: Set<String> = []
    @State private var pendingCleanup: Set<String> = []
    @State private var confirmCleanup = false
    @State private var details: AppCacheItem?

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var categoryItems: [AppCacheItem] {
        guard let category else { return model.items }
        return model.items.filter { $0.kind == category }
    }
    private var visibleItems: [AppCacheItem] {
        guard !term.isEmpty else { return categoryItems }
        return categoryItems.filter {
            $0.displayName.localizedCaseInsensitiveContains(term) || $0.bundleID.localizedCaseInsensitiveContains(term)
        }
    }
    private var selectedItems: [AppCacheItem] { model.items.filter { selection.contains($0.id) } }
    private var wideText: Bool { interfaceSize == .large || textSize >= .xLarge }

    var body: some View {
        List {

            if model.busy { progressSection }

            if model.lastScan != nil {
                overview
                results
            }
        }
        .navigationTitle(L("App Caches"))
        .navigationBarTitleDisplayMode(.inline)
        .samaeSearch(text: $query, prompt: L("Search apps or Bundle ID"))
        .samaeScreen()
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Refresh"), systemImage: "arrow.clockwise") { Task { await model.scan() } }
                    .labelStyle(.iconOnly)
                    .disabled(model.busy)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !selectedItems.isEmpty && !model.busy { cleanBar }
        }
        .task { if model.lastScan == nil { await model.scan() } }
        .refreshable { await model.scan() }
        .onChange(of: model.items.map(\.id)) { _, ids in selection.formIntersection(Set(ids)) }
        .sheet(item: $details) { item in AppCacheDetails(item: item) }
        .confirmationDialog(L("Clean cached files?"), isPresented: $confirmCleanup, titleVisibility: .visible) {
            Button(L("Clean Selected"), role: .destructive) {
                let ids = pendingCleanup
                Task { await model.clean(ids: ids) }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("This clears cache and temporary files from the selected locations."))
        }
        .alert(L("App Caches"), isPresented: Binding(
            get: { model.message != nil }, set: { if !$0 { model.message = nil } }
        )) {
            Button(L("OK")) { model.message = nil }
        } message: {
            Text(model.message ?? "")
        }
    }

    private var overview: some View {
        let visibleIDs = Set(visibleItems.map(\.id))
        let allVisibleSelected = visibleIDs.isSubset(of: selection)
        return Section {
            Picker(L("Category"), selection: $category) {
                Text(L("All")).tag(nil as CacheKind?)
                ForEach(CacheKind.allCases, id: \.self) { kind in
                    Text(kind.title).tag(Optional(kind))
                }
            }
            .pickerStyle(.menu)
            LabeledContent(L("Total cached data"), value: formatBytes(categoryItems.reduce(0) { $0 + $1.bytes }))
                .monospacedDigit()
            LabeledContent(L("Locations"), value: categoryItems.count.formatted())
                .monospacedDigit()
            if !visibleIDs.isEmpty {
                Button(allVisibleSelected ? L("Deselect Visible") : L("Select All Visible"),
                       systemImage: allVisibleSelected ? "circle" : "checkmark.circle") {
                    if allVisibleSelected { selection.subtract(visibleIDs) } else { selection.formUnion(visibleIDs) }
                }
            }
            if !selection.isEmpty {
                Button(L("Deselect All"), systemImage: "xmark.circle") { selection.removeAll() }
            }
        } footer: {
            if model.unreadableCount > 0 {
                Text(String(format: L("%d locations could not be read."), model.unreadableCount))
            }
            if let stamp = model.lastScan {
                Text(String(format: L("Last scan: %@"), stamp.formatted(date: .omitted, time: .shortened)))
            }
        }
        .themedCard()
        .disabled(model.busy)
    }

    @ViewBuilder
    private var results: some View {
        if visibleItems.isEmpty && !model.busy {
            if !term.isEmpty && !categoryItems.isEmpty {
                ContentUnavailableView.search(text: term).listRowBackground(Color.clear)
            } else {
                ContentUnavailableView {
                    Label(model.unreadableCount > 0 ? L("Scan incomplete") : L("No caches found"),
                          systemImage: model.unreadableCount > 0 ? "exclamationmark.triangle" : "tray")
                } actions: {
                    Button(L("Refresh")) { Task { await model.scan() } }
                        .buttonStyle(SamaeActionStyle())
                }
                .listRowBackground(Color.clear)
            }
        } else {
            ForEach(CacheKind.allCases, id: \.self) { kind in
                let rows = visibleItems.filter { $0.kind == kind }
                if !rows.isEmpty {
                    Section(kind.title) {
                        ForEach(rows) { item in cacheRow(item) }
                    }
                    .themedCard()
                }
            }
        }
    }

    private func cacheRow(_ item: AppCacheItem) -> some View {
        let selected = selection.contains(item.id)
        return HStack(spacing: interfaceSize.points(8)) {
            Button {
                if selected { selection.remove(item.id) } else { selection.insert(item.id) }
            } label: {
                SamaeAppRow(name: item.displayName, detail: formatBytes(item.bytes)) {
                    if item.kind == .appData {
                        AppIconView(bundleID: item.bundleID, name: item.displayName, size: 42)
                    } else {
                        SamaeIconBadge(icon: item.kind == .appGroups ? "folder.fill" : "puzzlepiece.extension",
                                      tint: .teal)
                    }
                } accessory: {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            Button {
                details = item
            } label: {
                Image(systemName: "info.circle").frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(L("Folder Details"))
        }
        .disabled(model.busy)
    }

    private var progressSection: some View {
        Section(L(model.scanning ? "Scan progress" : "Cleaning")) {
            VStack(alignment: .leading, spacing: 10) {
                ToolRow(icon: model.scanning ? "magnifyingglass" : "trash", tint: .teal,
                        title: L(model.scanning ? "Scanning app caches" : "Clearing cached files…"),
                        detail: model.folderName ?? "")
                if model.total > 0 {
                    ProgressView(value: Double(model.completed), total: Double(model.total)) {
                        Text(String(format: L("Checked %d of %d locations"), model.completed, model.total))
                            .font(.caption)
                    }
                } else {
                    ProgressView()
                }
            }
            .padding(.vertical, 4)
        }
        .themedCard()
    }

    private var cleanBar: some View {
        let layout = wideText
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(String(format: L("%d locations selected"), selectedItems.count))
                    .font(.subheadline.weight(.semibold))
                Text(formatBytes(selectedItems.reduce(0) { $0 + $1.bytes }))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(role: .destructive) {
                pendingCleanup = Set(selectedItems.map(\.id))
                confirmCleanup = true
            } label: {
                Label(L("Clean Selected"), systemImage: "trash")
            }
            .buttonStyle(SamaeActionStyle(prominent: true))
        }
        .cacheActionBarStyle()
    }
}

private struct AppCacheDetails: View {
    let item: AppCacheItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {

                Section {
                    LabeledContent(L("Category"), value: item.kind.title)
                    LabeledContent(L("Total cached data"), value: formatBytes(item.bytes))
                        .monospacedDigit()
                }
                .themedCard()

                Section(L("Cache Folders")) {
                    ForEach(item.folders) { folder in
                        VStack(alignment: .leading, spacing: 5) {
                            LabeledContent(folder.title, value: folder.bytes.map(formatBytes) ?? L("Unreadable"))
                                .monospacedDigit()
                            Text(folder.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .themedCard()
            }
            .samaeScreen()
            .navigationTitle(L("Folder Details"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { dismiss() }
                }
            }
        }
    }
}
