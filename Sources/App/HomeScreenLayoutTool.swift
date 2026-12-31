// SPDX-License-Identifier: GPL-3.0-only
//
//  HomeScreenLayoutTool.swift
//  Sort the Home Screen pages (by name, Apple-first, or grouped by first
//  letter) with a live preview — real app icons where available — before
//  applying. Folders and the dock are kept.
//
import SwiftUI
import UIKit
import PhotosUI
import ImageIO

@MainActor
final class HomeLayoutModel: ObservableObject {
    @Published var mode: IconLayout.SortMode = .nameAsc
    @Published private(set) var preview = HomeLayoutStore.Preview(pages: [], dock: [])
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var log: [String] = []
    @Published var alertMessage: String?
    @Published var offerRespring = false
    @Published var loaded = false
    @Published var hasBackup = false
    private var previewGeneration = 0

    func load() async {
        guard !busy else { return }
        busy = true; busyTitle = L("Reading Home Screen…")
        let result: Result<Bool, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try HomeLayoutStore.shared.load()
                return .success(HomeLayoutStore.shared.hasBackup())
            } catch {
                return .failure(error)
            }
        }.value
        busy = false
        switch result {
        case .success(let backup):
            loaded = true
            hasBackup = backup
            await rebuild()
        case .failure(let error):
            alertMessage = error.localizedDescription
        }
    }

    func rebuild() async {
        guard loaded else { return }
        previewGeneration += 1
        let generation = previewGeneration
        let requestedMode = mode
        let result = await Task.detached(priority: .userInitiated) {
            HomeLayoutStore.shared.preview(mode: requestedMode)
        }.value
        guard !Task.isCancelled, generation == previewGeneration, requestedMode == mode else { return }
        preview = result
    }

    func apply() async {
        guard loaded, !busy else { return }
        busy = true; busyTitle = L("Applying layout…")
        let m = mode
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do { try HomeLayoutStore.shared.applySorted(mode: m); return .success(()) }
            catch { return .failure(error) }
        }.value
        busy = false
        switch result {
        case .success:
            hasBackup = true
            offerRespring = true
            alertMessage = L("Layout applied. Refresh SpringBoard to see the new order.")
        case .failure(let error):
            alertMessage = error.localizedDescription
        }
    }

    func backupNow() async {
        guard !busy else { return }
        busy = true; busyTitle = L("Backing up…")
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do { try HomeLayoutStore.shared.backupCurrent(); return .success(()) }
            catch { return .failure(error) }
        }.value
        busy = false
        switch result {
        case .success: hasBackup = true; alertMessage = L("Layout backed up.")
        case .failure(let error): alertMessage = error.localizedDescription
        }
    }

    func restore() async {
        guard !busy else { return }
        busy = true; busyTitle = L("Restoring…")
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do { try HomeLayoutStore.shared.restoreBackup(); return .success(()) }
            catch { return .failure(error) }
        }.value
        busy = false
        switch result {
        case .success:
            offerRespring = true
            alertMessage = L("Layout restored. Refresh SpringBoard to see it.")
            await rebuild()
        case .failure(let error):
            alertMessage = error.localizedDescription
        }
    }
}

/// One preview tile: a real app icon when the bundle ships a loose PNG,
/// otherwise a folder glyph (folders) or a placeholder (apps without one).
private struct SlotTile: View {
    let slot: HomeLayoutStore.SlotInfo
    var size: CGFloat = 38
    @State private var webClipIcon: UIImage?

    var body: some View {
        if slot.isFolder {
            tile(Color.gray.opacity(0.25), symbol: "folder.fill")
        } else if let path = slot.iconPath {
            Group {
                if let webClipIcon {
                    Image(uiImage: webClipIcon).resizable().scaledToFill()
                } else {
                    tile(Color.accentColor.opacity(0.15), symbol: "safari")
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.25))
            .task(id: path) {
                webClipIcon = nil
                let icon = await Task.detached(priority: .utility) { WebClipIndex.image(atPath: path) }.value
                if !Task.isCancelled { webClipIcon = icon }
            }
        } else {
            AppIconView(bundleID: slot.bundleID ?? "", name: slot.name, size: size, scalesWithInterface: false)
        }
    }

    private func tile(_ fill: Color, symbol: String) -> some View {
        RoundedRectangle(cornerRadius: size * 0.25)
            .fill(fill)
            .overlay(Image(systemName: symbol).foregroundStyle(.secondary))
            .frame(width: size, height: size)
    }
}

struct HomeScreenLayoutTool: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = HomeLayoutModel()
    @AppStorage(AppThemeStore.key) private var themeID = "default"

    @State private var pageIndex = 0
    @State private var wallpaperItem: PhotosPickerItem?
    @State private var wallpaper: CGImage?
    @State private var activeWallpaper: CGImage?
    @State private var loadingWallpaper = false

    var body: some View {
        List {
            if model.loaded && model.preview.pages.isEmpty {
                Section {
                    ContentUnavailableView(L("No Home Screen pages"), systemImage: "square.grid.3x3")
                }
                .themedCard()
            } else if model.preview.pages.indices.contains(pageIndex) {
                Section {
                    VStack(spacing: 14) {
                        phonePreview(page: model.preview.pages[pageIndex])
                        if model.preview.pages.count > 1 {
                            pageControls
                        }
                    }
                    .frame(maxWidth: .infinity)
                } header: {
                    Text(L("Preview"))
                }
                .themedCard()

                Section {
                    PhotosPicker(selection: $wallpaperItem, matching: .images) {
                        Label(L("Choose Preview Wallpaper"), systemImage: "photo")
                    }
                    .disabled(loadingWallpaper)
                    if loadingWallpaper {
                        ProgressView()
                    }
                    if wallpaper != nil {
                        Button(role: .destructive) {
                            wallpaperItem = nil
                            wallpaper = nil
                        } label: {
                            Label(activeWallpaper == nil ? L("Remove Preview Wallpaper") : L("Use Current Wallpaper"),
                                  systemImage: "arrow.uturn.backward")
                        }
                    }
                } footer: {
                    if wallpaper == nil, activeWallpaper != nil {
                        Text(L("Showing the current Home Screen wallpaper."))
                    }
                }
                .themedCard()
            }

            Section {
                Picker(selection: $model.mode) {
                    Label(L("Name A–Z"), systemImage: "textformat.abc").tag(IconLayout.SortMode.nameAsc)
                    Label(L("Name Z–A"), systemImage: "arrow.up").tag(IconLayout.SortMode.nameDesc)
                    Label(L("Apple apps first"), systemImage: "apple.logo").tag(IconLayout.SortMode.appleFirst)
                    Label(L("Group by first letter"), systemImage: "folder").tag(IconLayout.SortMode.firstLetter)
                    Label(L("Sort by icon color"), systemImage: "paintpalette").tag(IconLayout.SortMode.iconColor)
                } label: {
                    Label(L("Sort by"), systemImage: "arrow.up.arrow.down")
                }
                .pickerStyle(.menu)
            } footer: {
                Text(L("Reorders your Home Screen pages. The dock and folder contents are left as they are."))
            }
            .themedCard()

            Section {
                Button(L("Back up current layout"), systemImage: "arrow.down.circle") { Task { await model.backupNow() } }
                Button { Task { await model.restore() } } label: {
                    Label(L("Restore layout backup"), systemImage: "arrow.uturn.backward")
                }
                .disabled(!model.hasBackup)
            } header: {
                Text(L("Backup"))
            } footer: {
                Text(L("A backup is saved automatically the first time you apply, so you can always restore your original layout."))
            }
            .themedCard()
        }
        .navigationTitle(L("Home Screen Layout"))
        .navigationBarTitleDisplayMode(.automatic)
        .themedScreenBackground(themeID)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Apply")) { Task { await model.apply() } }
                    .buttonStyle(.plain)
                    .fontWeight(.semibold)
                    .disabled(model.busy || !model.loaded)
            }
        }
        .task { if !model.loaded { await model.load() } }
        .task(id: model.mode) { await model.rebuild() }
        .task(id: wallpaperItem) { await loadWallpaper(wallpaperItem) }
        .task(id: scenePhase) {
            if scenePhase == .active { await loadActiveWallpaper() }
        }
        .onChange(of: model.preview.pages.count) {
            pageIndex = min(pageIndex, max(0, model.preview.pages.count - 1))
        }
        .overlay { if model.busy { BusyOverlay(title: model.busyTitle, log: model.log) } }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .alert(Brand.name, isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            if model.offerRespring {
                Button(L("Refresh SpringBoard")) { model.alertMessage = nil; model.offerRespring = false; app.respring() }
                Button(L("Later"), role: .cancel) { model.alertMessage = nil; model.offerRespring = false }
            } else {
                Button(L("OK")) { model.alertMessage = nil }
            }
        } message: {
            Text(model.alertMessage ?? "")
        }
    }

    private var pageControls: some View {
        HStack(spacing: 18) {
            Button {
                pageIndex -= 1
            } label: {
                Image(systemName: "chevron.backward")
                    .frame(width: 44, height: 44)
            }
            .disabled(pageIndex == 0)
            .accessibilityLabel(L("Previous Page"))

            Picker(L("Page"), selection: $pageIndex) {
                ForEach(model.preview.pages.indices, id: \.self) { index in
                    Text(String(format: L("Page %d"), index + 1)).tag(index)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()

            Button {
                pageIndex += 1
            } label: {
                Image(systemName: "chevron.forward")
                    .frame(width: 44, height: 44)
            }
            .disabled(pageIndex + 1 >= model.preview.pages.count)
            .accessibilityLabel(L("Next Page"))
        }
        .buttonStyle(.borderless)
    }

    private func phonePreview(page: [HomeLayoutStore.SlotInfo]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 36)
        return VStack(spacing: 12) {
            Capsule()
                .fill(.black)
                .frame(width: 58, height: 15)
                .accessibilityHidden(true)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 12) {
                ForEach(Array(page.enumerated()), id: \.offset) { _, slot in
                    VStack(spacing: 4) {
                        SlotTile(slot: slot)
                            .accessibilityHidden(true)
                        Text(slot.name)
                            .font(.caption2)
                            .lineLimit(1)
                            .shadow(color: .black, radius: 2)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(slot.isFolder ? String(format: L("%d apps"), slot.count) : "")
                    .frame(maxWidth: .infinity)
                }
            }
            .id(pageIndex)

            Spacer(minLength: 12)

            if !model.preview.dock.isEmpty {
                let dock = model.preview.dock
                let size: CGFloat = dock.count > 5 ? 26 : 34
                LazyVGrid(columns: [GridItem(.adaptive(minimum: size, maximum: size + 8), spacing: 6)], spacing: 6) {
                    ForEach(Array(dock.enumerated()), id: \.offset) { _, slot in
                        SlotTile(slot: slot, size: size)
                            .accessibilityLabel(slot.name)
                    }
                }
                .padding(8)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 19))
            }

            Capsule()
                .fill(.white.opacity(0.8))
                .frame(width: 82, height: 4)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 14)
        .frame(maxWidth: 290, minHeight: 465)
        .foregroundStyle(.white)
        .background {
            GeometryReader { geometry in
                if let wallpaper = wallpaper ?? activeWallpaper {
                    Image(decorative: wallpaper, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .overlay(.black.opacity(0.22))
                } else {
                    let accent = AppThemeStore.theme(for: themeID).accent
                    LinearGradient(colors: [accent, .indigo, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .accessibilityHidden(true)
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.28), lineWidth: 3).allowsHitTesting(false) }
    }

    private func loadWallpaper(_ item: PhotosPickerItem?) async {
        guard let item else { loadingWallpaper = false; return }
        loadingWallpaper = true
        defer { if !Task.isCancelled { loadingWallpaper = false } }
        do {
            guard let data = try await item.loadTransferable(type: Data.self) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let image = await Task.detached(priority: .utility) {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil as CGImage? }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1200,
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
            guard !Task.isCancelled else { return }
            guard let image else { throw CocoaError(.fileReadCorruptFile) }
            wallpaper = image
        } catch {
            if !Task.isCancelled { model.alertMessage = error.localizedDescription }
        }
    }

    private func loadActiveWallpaper() async {
        let cachedPath = PosterBoardBridge.shared.containerPath
        let worker = Task.detached(priority: .utility) {
            let path = cachedPath.isEmpty ? CSStoreEngine.shared.resolvePosterBoardContainerPath() : cachedPath
            return ActiveHomeWallpaper.preview(containerPath: path)
        }
        let image = await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
        guard !Task.isCancelled else { return }
        activeWallpaper = image
    }

}
