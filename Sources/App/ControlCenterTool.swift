// SPDX-License-Identifier: GPL-3.0-only

import SwiftUI

struct ControlCenterTool: View {
    var body: some View {
        List {

            Section {
                NavigationLink {
                    ControlCenterEditor(file: .layout)
                } label: {
                    ToolRow(icon: "square.grid.2x2.fill", tint: .teal,
                            title: L("Control Center Layout"), detail: L("Preview pages, reorder controls, and try presets"))
                }
                NavigationLink {
                    SpringBoardTool(domains: ControlCenterPreferences.domains, titleKey: "Control Center Options",
                                    onlyGroups: ControlCenterPreferences.groups)
                } label: {
                    ToolRow(icon: "slider.horizontal.3", tint: .blue,
                            title: L("Control Center Options"), detail: L("Appearance, module visibility, and diagnostics"))
                }
                NavigationLink {
                    ControlCenterEditor(file: .modules)
                } label: {
                    ToolRow(icon: "square.stack.3d.up", tint: .indigo,
                            title: L("Legacy Modules"), detail: L("Enable or disable modules in the legacy configuration"))
                }
            }
            .themedCard()
        }
        .navigationTitle(L("Control Center"))
        .samaeScreen()
    }
}

private struct ControlCenterEditor: View {
    let file: ControlCenterStore.File

    @EnvironmentObject private var app: AppModel
    @State private var pages: [ControlCenterPage] = []
    @State private var modules: [ControlCenterLegacyModule] = []
    @State private var baseline: Data?
    @State private var savedOrder: [[String]] = []
    @State private var savedModuleStates: [Bool] = []
    @State private var selectedPage = 0
    @State private var hasBackup = false
    @State private var busy = false
    @State private var loadError: String?
    @State private var message: String?
    @State private var offerRefresh = false
    @State private var confirmRestore = false

    private enum Operation: Equatable { case load, apply, restore }

    private var title: String { file == .layout ? L("Control Center Layout") : L("Legacy Modules") }

    private var hasChanges: Bool {
        file == .layout
            ? pages.map { $0.controls.map(\.id) } != savedOrder
            : modules.map(\.enabled) != savedModuleStates
    }

    var body: some View {
        List {
            if let loadError {
                Section {
                    ContentUnavailableView {
                        Label(L("Couldn’t Load Control Center"), systemImage: "switch.2")
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button(L("Retry")) { Task { await run(.load) } }
                    }
                }
                .listRowBackground(Color.clear)
            } else if baseline != nil {
                if file == .layout {
                    layoutSections
                } else {
                    moduleSection
                }
            }

            if hasChanges || hasBackup {
                Section(L("Backup")) {
                    if baseline != nil && hasChanges {
                        Button(L("Discard Changes"), systemImage: "arrow.counterclockwise") {
                            Task { await run(.load) }
                        }
                    }
                    if hasBackup {
                        Button(L("Restore Backup"), systemImage: "clock.arrow.circlepath", role: .destructive) {
                            confirmRestore = true
                        }
                    }
                }
                .themedCard()
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .samaeScreen()
        .disabled(busy)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if file == .layout, pages.indices.contains(selectedPage), pages[selectedPage].controls.count > 1 {
                    EditButton().buttonStyle(.plain)
                }
                if baseline != nil && hasChanges {
                    Button(L("Apply")) { Task { await run(.apply) } }
                        .samaeApplyCapsule()
                        .disabled(busy || baseline == nil)
                }
            }
        }
        .overlay {
            if busy {
                ProgressView()
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
            }
        }
        .task { if baseline == nil, loadError == nil { await run(.load) } }
        .refreshable { if !hasChanges { await run(.load) } }
        .confirmationDialog(L("Restore Backup"), isPresented: $confirmRestore, titleVisibility: .visible) {
            Button(L("Restore"), role: .destructive) { Task { await run(.restore) } }
            Button(L("Cancel"), role: .cancel) {}
        }
        .resultBubble(message: Binding(get: { message }, set: { message = $0 }), when: !offerRefresh)
        .alert(Brand.name, isPresented: Binding(
            get: { message != nil && offerRefresh },
            set: { if !$0 { message = nil } }
        )) {
            Button(L("Refresh SpringBoard")) { message = nil; app.respring() }
            Button(L("Later"), role: .cancel) {}

        } message: {
            Text(message ?? "")
        }
    }

    @ViewBuilder
    private var layoutSections: some View {
        if pages.indices.contains(selectedPage) {
            let page = pages[selectedPage]
            Section {
                ControlCenterGrid(page: page)
            } header: {
                Text(L("Layout Preview"))
            }
            .themedCard()

            if pages.count > 1 {
                Section {
                    Picker(L("Page"), selection: $selectedPage) {
                        ForEach(pages.indices, id: \.self) { index in
                            Text(String(format: L("Page %d"), index + 1)).tag(index)
                        }
                    }
                    .pickerStyle(.menu)
                }
                .themedCard()
            }

            if !page.controls.isEmpty {
                Section {
                    ForEach(ControlCenterPreset.allCases) { preset in
                        Button {
                            pages[selectedPage].controls = preset.ordered(page.controls)
                        } label: {
                            Label(preset.title, systemImage: preset.symbol)
                        }
                        .disabled(preset.ordered(page.controls).map(\.id) == page.controls.map(\.id))
                    }
                } header: {
                    Text(L("Presets"))
                } footer: {
                    Text(L("Presets reorder existing controls on this page. Apply saves the preview."))
                }
                .themedCard()

                Section {
                    ForEach(page.controls) { control in
                        Label(control.title, systemImage: control.symbol)
                    }
                    .onMove { from, destination in
                        pages[selectedPage].controls.move(fromOffsets: from, toOffset: destination)
                    }
                } header: {
                    Text(L("Controls"))
                } footer: {
                    Text(L("Tap Edit to reorder controls. Saving a reordered page resets its pinned positions."))
                }
                .themedCard()
            }
        } else {
            ContentUnavailableView(L("No Control Center pages"), systemImage: "square.grid.2x2")
                .listRowBackground(Color.clear)
        }
    }

    private var moduleSection: some View {
        Section {
            if modules.isEmpty {
                Text(L("No legacy modules found."))
                    .foregroundStyle(.secondary)
            } else {
                ForEach($modules) { $module in
                    let label = ControlCenterControl.label(for: module.id)
                    Toggle(isOn: $module.enabled) { Label(label.0, systemImage: label.1) }
                }
            }
        } header: {
            Text(L("Legacy Modules"))
        } footer: {
            Text(L("These options use the legacy module list. Modern pages are managed in Control Center Layout."))
        }
        .themedCard()
    }

    private func run(_ operation: Operation) async {
        guard !busy else { return }
        busy = true
        offerRefresh = false
        defer { busy = false }
        let store = ControlCenterStore.shared
        do {
            if operation == .restore { try await store.restore(file) }
            switch file {
            case .layout:
                let result: ControlCenterStore.Snapshot<[ControlCenterPage]>
                if operation == .apply, let baseline {
                    result = try await store.applyLayout(pages, baseline: baseline)
                } else {
                    result = try await store.layout()
                }
                pages = result.value
                savedOrder = pages.map { $0.controls.map(\.id) }
                selectedPage = min(selectedPage, max(0, pages.count - 1))
                baseline = result.baseline
                hasBackup = result.hasBackup
            case .modules:
                let result: ControlCenterStore.Snapshot<[ControlCenterLegacyModule]>
                if operation == .apply, let baseline {
                    result = try await store.applyModules(modules, baseline: baseline)
                } else {
                    result = try await store.modules()
                }
                modules = result.value
                savedModuleStates = modules.map(\.enabled)
                baseline = result.baseline
                hasBackup = result.hasBackup
            }
            loadError = nil
            if operation != .load {
                offerRefresh = true
                message = operation == .restore
                    ? L("Backup restored. Refresh SpringBoard to apply.")
                    : L("Control Center saved. Refresh SpringBoard to apply.")
            }
        } catch {
            hasBackup = await store.hasBackup(file)
            if baseline == nil {
                loadError = error.localizedDescription
            } else {
                message = error.localizedDescription
            }
        }
    }
}

private struct ControlCenterGrid: View {
    let page: ControlCenterPage

    private struct Placement: Identifiable {
        let control: ControlCenterControl
        let column: Int
        let row: Int
        let width: Int
        let height: Int
        var id: String { control.id }
    }

    var body: some View {
        let tiles = packed()
        let rows = tiles.map { $0.row + $0.height }.max() ?? 1
        let size = CGFloat(min(52, 254 / page.columns))
        let spacing: CGFloat = 6
        let step = size + spacing

        ZStack(alignment: .topLeading) {
            ForEach(tiles) { tile in
                Image(systemName: tile.control.symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: CGFloat(tile.width) * step - spacing,
                           height: CGFloat(tile.height) * step - spacing)
                    .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 13))
                    .offset(x: CGFloat(tile.column) * step, y: CGFloat(tile.row) * step)
                    .accessibilityLabel(tile.control.title)
            }
        }
        .frame(width: CGFloat(page.columns) * step - spacing, height: CGFloat(rows) * step - spacing, alignment: .topLeading)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    private func packed() -> [Placement] {
        var occupied = Set<Int>()
        return page.controls.map { control in
            let width = min(page.columns, control.footprint.width)
            let height = control.footprint.height
            var position = 0
            while true {
                let column = position % page.columns
                if column + width <= page.columns {
                    let cells = (0..<height).flatMap { row in
                        (0..<width).map { position + row * page.columns + $0 }
                    }
                    if occupied.isDisjoint(with: cells) {
                        occupied.formUnion(cells)
                        return Placement(control: control, column: column, row: position / page.columns,
                                         width: width, height: height)
                    }
                }
                position += 1
            }
        }
    }
}
