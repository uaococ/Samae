// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeTerminusAppIconTool.swift
//  真·改应用图标：直接重编目标 app 的 Assets.car（CoreUI 写入器）+ apfs 写回 + 清缓存。
//  列表（左图标右名字）→ 选 app → 选新图（浅色/暗色）→ 应用。
//
//  写入链路按 iOS 27.2.1 CoreUI 真实 selector 实现，真机行为以 Samae Terminus 日志为准。
//  暗色（UIAppearanceDark）写入待浅色跑通后接 key 层。
//

import SwiftUI
import PhotosUI
import UIKit

struct SamaeTerminusAppIconTool: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.samaeInterfaceSize) private var interfaceSize
    // Set whenever an icon is applied/restored without respringing, so the user
    // can change several icons and reload them all with a single respring.
    @AppStorage("samae.terminus.appicon.pendingRespring") private var pendingRespring = false

    struct AppEntry: Identifiable {
        let bundleID: String, name: String, hasCar: Bool
        var id: String { bundleID }
    }
    @State private var apps: [AppEntry] = []
    @State private var appsLoaded = false
    @State private var search = ""

    private var filteredApps: [AppEntry] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let base = q.isEmpty ? apps
            : apps.filter { $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q) }
        return base.sorted {
            $0.hasCar != $1.hasCar ? $0.hasCar
                : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    var body: some View {
            List {

                if pendingRespring {
                    Section {
                        Button {
                            pendingRespring = false
                            model.respring()
                        } label: {
                            Label(L("Refresh Home Screen now (one respring)"),
                                  systemImage: "arrow.clockwise.circle.fill")
                                .font(.headline)
                        }
                    } footer: {
                        Text(L("You changed one or more icons. They are already saved — refresh once to reload them all at the same time."))
                    }
                    .themedCard()
                }
                Section {
                    if !appsLoaded {
                        HStack { ProgressView(); Text(L("Loading installed apps…")).foregroundStyle(.secondary) }
                    } else if filteredApps.isEmpty {
                        if search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            ContentUnavailableView(L("No installed apps found."), systemImage: "app.dashed")
                        } else {
                            ContentUnavailableView.search(text: search)
                        }
                    } else {
                        ForEach(filteredApps) { app in
                            NavigationLink {
                                SamaeTerminusAppIconDetailView(bundleID: app.bundleID, appName: app.name)
                            } label: {
                                HStack(spacing: 12) {
                                    SamaeTerminusAppIconThumbnail(bundleID: app.bundleID)
                                        .frame(width: interfaceSize.points(44), height: interfaceSize.points(44))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(app.name.isEmpty ? app.bundleID : app.name)
                                        Text(app.bundleID).font(.caption.monospaced())
                                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                    }
                                    Spacer(minLength: 0)
                                    if !app.hasCar {
                                        Image(systemName: "minus.circle")
                                            .foregroundStyle(.tertiary)
                                            .accessibilityLabel(L("no CAR"))
                                    }
                                }
                            }
                            .disabled(!app.hasCar)
                        }
                    }
                } footer: {
                    Text(L("Pick an app, then replace its real icon by rebuilding its Assets.car. Apps without an Assets.car are not supported."))
                }
                .themedCard()
            }
            .samaeSearch(text: $search, prompt: L("Search apps"))
            .task { await loadApps() }
        .samaeScreen()
        .navigationTitle(L("Modify App Icon"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func loadApps() async {
        guard !appsLoaded else { return }
        let allowed = await Task.detached(priority: .userInitiated) { SamaeTerminusAccess.ensureAccess() }.value
        guard allowed else { appsLoaded = true; return }
        let list = await Task.detached(priority: .userInitiated) { () -> [AppEntry] in
            SamaeTerminusCarIconListApps().compactMap { d in
                guard let bid = d["bundleID"] as? String else { return nil }
                return AppEntry(bundleID: bid,
                              name: (d["name"] as? String) ?? bid,
                              hasCar: (d["hasCar"] as? NSNumber)?.boolValue ?? false)
            }
        }.value
        apps = list
        appsLoaded = true
    }
}

// MARK: - Detail / apply

struct SamaeTerminusAppIconDetailView: View {
    let bundleID: String
    let appName: String

    @EnvironmentObject private var model: AppModel
    @Environment(\.samaeInterfaceSize) private var interfaceSize
    @AppStorage("samae.terminus.appicon.pendingRespring") private var pendingRespring = false
    @State private var lightItem: PhotosPickerItem?
    @State private var lightImage: UIImage?
    @State private var darkItem: PhotosPickerItem?
    @State private var darkImage: UIImage?
    @State private var busy = false
    @State private var feedback: ToolOperationFeedback?
    @State private var iconInfo: [[AnyHashable: Any]]?   // nil = not inspected yet
    @State private var layered = false                   // iOS 26 Liquid Glass layered icon

    var body: some View {
        List {
            Section {
                HStack(spacing: 16) {
                    SamaeTerminusAppIconThumbnail(bundleID: bundleID)
                        .frame(width: interfaceSize.points(60), height: interfaceSize.points(60))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(appName).font(.headline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(bundleID).font(.caption.monospaced()).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .themedCard()

            if let iconInfo, iconInfo.isEmpty {
                Section {
                    Label(L("This app's icon is not inside its Assets.car (likely a loose PNG). Editing the car cannot change it."),
                          systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
                .themedCard()
            } else if layered {
                Section {
                    Label(L("This app uses an iOS 26 layered (Liquid Glass) icon. Replacing it may not fully take effect — support is not guaranteed."),
                          systemImage: "square.3.layers.3d")
                        .font(.footnote).foregroundStyle(.orange)
                }
                .themedCard()
            }

            Section {
                iconSlot(title: L("Light icon"), image: lightImage, item: $lightItem)
                iconSlot(title: L("Dark icon"), image: darkImage, item: $darkItem)
                Button { apply() } label: {
                    Label(L("Apply icon"), systemImage: "checkmark.circle")
                }
                .disabled(busy || (lightImage == nil && darkImage == nil) || (iconInfo?.isEmpty ?? false))
            } footer: {
                Text(L("Set a light and/or dark icon, then tap Apply — it saves to this app without respringing. Change as many apps as you want, then refresh once from the list to reload them all. A backup is saved first; use Restore to revert."))
            }
            .themedCard()

            Section {
                Button { refresh() } label: {
                    Label(L("Refresh icon cache (respring)"), systemImage: "arrow.clockwise")
                }.disabled(busy)
                Button(role: .destructive) { restore() } label: {
                    Label(L("Restore original icon"), systemImage: "arrow.uturn.backward")
                }.disabled(busy)
            } footer: {
                Text(L("If the home screen still shows the old icon, tap Refresh to invalidate the icon cache and respring."))
            }
            .themedCard()

            if let feedback {
                Section { ToolFeedbackRow(feedback: feedback) }
            }
        }
        .samaeScreen()
        .navigationTitle(appName)
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if busy { ProgressView().controlSize(.large) } }
        .task(id: bundleID) {
            let bid = bundleID
            // Restore previously-applied icons into the slots so the page reflects
            // what is currently on this app (persisted across launches).
            if lightImage == nil { lightImage = SamaeTerminusAppIconApply.loadApplied(bid, dark: false) }
            if darkImage == nil { darkImage = SamaeTerminusAppIconApply.loadApplied(bid, dark: true) }
            let result = await Task.detached(priority: .userInitiated) {
                SamaeTerminusAppIconApply.inspect(bundleID: bid)
            }.value
            iconInfo = result.icons
            layered = result.layered
        }
        .onChange(of: lightItem) { item in load(item) { lightImage = $0 } }
        .onChange(of: darkItem) { item in load(item) { darkImage = $0 } }
    }

    @ViewBuilder
    private func iconSlot(title: String, image: UIImage?, item: Binding<PhotosPickerItem?>) -> some View {
        PhotosPicker(selection: item, matching: .images) {
            HStack(spacing: 12) {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                } else {
                    RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.92))
                        .frame(width: 44, height: 44)
                        .overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                }
                Text(title)
                Spacer()
                Text(image == nil ? L("Choose") : L("Change")).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func load(_ item: PhotosPickerItem?, into set: @escaping (UIImage) -> Void) {
        guard let item else { return }
        Task {
            if let data = try? await item.loadTransferable(type: Data.self),
               let img = UIImage(data: data) { set(img) }
        }
    }

    private func apply() {
        busy = true; feedback = nil
        let bid = bundleID
        let lightUI = lightImage, darkUI = darkImage
        let light = lightImage?.cgImage
        let dark = darkImage?.cgImage
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) {
                SamaeTerminusAppIconApply.apply(bundleID: bid, light: light, dark: dark)
            }.value
            busy = false
            if result.kind == .success || result.kind == .warning {
                // Persist the chosen images so the slots still show them next time.
                SamaeTerminusAppIconApply.saveApplied(bid, light: lightUI, dark: darkUI)
            }
            // The car is already written to disk here. Don't respring per icon —
            // flag a pending refresh so the user can change several icons and
            // reload them all with a single respring from the list page.
            if result.kind == .success {
                pendingRespring = true
                feedback = ToolOperationFeedback(
                    kind: .success,
                    title: L("Icon saved"),
                    detail: L("Change more icons if you like, then go back and tap “Refresh Home Screen” to apply them all with a single respring."))
            } else {
                feedback = result
            }
        }
    }

    private func refresh() {
        busy = true; feedback = nil
        let bid = bundleID
        Task { @MainActor in
            await Task.detached(priority: .userInitiated) {
                SamaeTerminusCarIconInvalidateIconCache(bid)
            }.value
            busy = false
            pendingRespring = false   // this respring reloads every pending change
            model.respring()   // same respring as the home page
        }
    }

    private func restore() {
        busy = true; feedback = nil
        let bid = bundleID
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) {
                SamaeTerminusAppIconApply.restore(bundleID: bid)
            }.value
            feedback = result
            busy = false
            if result.kind == .success {
                lightImage = nil; darkImage = nil   // slots reflect the reverted state
                pendingRespring = true              // batch with other changes
            }
        }
    }
}

// MARK: - Apply orchestration (locate → rebuild car → apfs write-back → bust cache)

enum SamaeTerminusAppIconApply {
    private static var backupDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TerminusAppIconOriginals", isDirectory: true)
    }
    private static func backupURL(_ bundleID: String) -> URL {
        backupDir.appendingPathComponent(bundleID + ".car")
    }

    // Persisted copies of the images the user applied, so the detail page can
    // re-show them next launch (otherwise the slots look empty / unchanged).
    private static var appliedDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TerminusAppIconApplied", isDirectory: true)
    }
    private static func appliedURL(_ bundleID: String, dark: Bool) -> URL {
        appliedDir.appendingPathComponent("\(bundleID).\(dark ? "dark" : "light").png")
    }
    static func saveApplied(_ bundleID: String, light: UIImage?, dark: UIImage?) {
        try? FileManager.default.createDirectory(at: appliedDir, withIntermediateDirectories: true)
        if let light, let d = light.pngData() { try? d.write(to: appliedURL(bundleID, dark: false), options: .atomic) }
        if let dark, let d = dark.pngData() { try? d.write(to: appliedURL(bundleID, dark: true), options: .atomic) }
    }
    static func loadApplied(_ bundleID: String, dark: Bool) -> UIImage? {
        guard let d = try? Data(contentsOf: appliedURL(bundleID, dark: dark)) else { return nil }
        return UIImage(data: d)
    }
    private static func clearApplied(_ bundleID: String) {
        try? FileManager.default.removeItem(at: appliedURL(bundleID, dark: false))
        try? FileManager.default.removeItem(at: appliedURL(bundleID, dark: true))
    }

    /// Reports the app's AppIcon renditions inside its Assets.car (empty = icon is
    /// not in the car, e.g. a loose PNG, so car editing cannot change it).
    static func inspect(bundleID: String) -> (icons: [[AnyHashable: Any]], layered: Bool) {
        guard SamaeTerminusAccess.ensureAccess() else { return ([], false) }
        var iconName: NSString?, failure: NSString?
        guard let car = SamaeTerminusCarIconLocate(bundleID, &iconName, &failure) else { return ([], false) }
        let icons = (SamaeTerminusCarIconInspectIcons(car, nil) ?? []).map { $0 }
        return (icons, SamaeTerminusCarIconHasLayeredIcon(car))
    }

    static func apply(bundleID: String, light: CGImage?, dark: CGImage?) -> ToolOperationFeedback {
        guard SamaeTerminusAccess.ensureAccess() else { return err(L("Terminus is not active"), SamaeTerminusAccess.statusText as NSString) }
        guard light != nil || dark != nil else { return err(L("No icon selected"), nil) }
        var iconName: NSString?, failure: NSString?
        guard let car = SamaeTerminusCarIconLocate(bundleID, &iconName, &failure) else {
            return err(L("Could not locate the app's Assets.car"), failure)
        }
        if !FileManager.default.fileExists(atPath: backupURL(bundleID).path) {
            try? FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)
            if let data = SamaeTerminusFileBackend.shared.readFile(at: car) ?? FileManager.default.contents(atPath: car) {
                try? data.write(to: backupURL(bundleID), options: .atomic)
            }
        }
        var replaced: Int = 0, createdDark: ObjCBool = false, f2: NSString?
        // Key-preserving CoreUI re-encode of the AppIcon renditions (AssetCatalogWrapper
        // recipe): reuses each rendition's key, rebuilds its CSI from the new image,
        // compacts the car. Dark variant synthesized when the app ships none.
        guard let tempCar = SamaeTerminusCarIconBuildPatched2(car, light, dark, &replaced, &createdDark, &f2) else {
            return err(L("Could not rebuild the Assets.car"), f2)
        }
        defer { try? FileManager.default.removeItem(atPath: tempCar) }
        guard let newBytes = FileManager.default.contents(atPath: tempCar) else {
            return err(L("Could not read the rebuilt Assets.car"), nil)
        }
        // Replace the car through the Terminus file backend, then invalidate
        // IconServices so the respring renders the new icon.
        let (writeErr, writeInfo) = writeBack(newBytes, to: car)
        if let e = writeErr { return err(L("Could not write the Assets.car back"), e as NSString) }
        // Tell iconservicesagent to drop this app's rendered icon so it re-renders
        // from the changed CAR; respring alone does not invalidate the cache.
        SamaeTerminusCarIconInvalidateIconCache(bundleID)
        var detail = "\(L("Replaced renditions")): \(replaced)"
        if createdDark.boolValue { detail += " · " + L("dark icon synthesized") }
        detail += " · " + writeInfo
        let persisted = writeErr == nil
        return ToolOperationFeedback(kind: persisted ? .success : .warning,
                                     title: persisted ? L("Icon applied") : L("Written but not verified on disk"),
                                     detail: detail)
    }

    static func restore(bundleID: String) -> ToolOperationFeedback {
        guard SamaeTerminusAccess.ensureAccess() else { return err(L("Terminus is not active"), SamaeTerminusAccess.statusText as NSString) }
        guard let data = try? Data(contentsOf: backupURL(bundleID)) else {
            return ToolOperationFeedback(kind: .warning, title: L("No backup to restore"))
        }
        var iconName: NSString?, failure: NSString?
        guard let car = SamaeTerminusCarIconLocate(bundleID, &iconName, &failure) else {
            return err(L("Could not locate the app's Assets.car"), failure)
        }
        let (writeErr, writeInfo) = writeBack(data, to: car)
        if let e = writeErr { return err(L("Could not write the Assets.car back"), e as NSString) }
        SamaeTerminusCarIconInvalidateIconCache(bundleID)
        clearApplied(bundleID)
        return ToolOperationFeedback(kind: .success, title: L("Original icon restored"), detail: writeInfo)
    }

    /// Writes `data` (any size) back over the car in another app's bundle using
    /// Samae's Terminus file backend. Returns (error, info); `info` carries the
    /// backend's verified on-disk result for the UI.
    private static func writeBack(_ data: Data, to path: String) -> (err: String?, info: String) {
        let result = SamaeTerminusFileBackend.writeDirectly(data, to: path)
        return result.ok ? (nil, result.message) : (result.message, "")
    }

    private static func err(_ title: String, _ detail: NSString?) -> ToolOperationFeedback {
        ToolOperationFeedback(kind: .error, title: title, detail: detail as String?)
    }
}

// MARK: - App icon thumbnail

/// Serializes + caches app-icon lookups. The private icon API talks to
/// iconservicesagent over XPC; firing it per-row concurrently is slow and
/// hammers the daemon, so loads run one at a time through this actor and the
/// result is cached.
actor SamaeTerminusAppIconLoader {
    static let shared = SamaeTerminusAppIconLoader()
    private let cache = NSCache<NSString, UIImage>()
    func icon(_ bundleID: String) -> UIImage? {
        if let c = cache.object(forKey: bundleID as NSString) { return c }
        guard let img = SamaeTerminusCarIconAppIcon(bundleID) else { return nil }
        cache.setObject(img, forKey: bundleID as NSString)
        return img
    }
}

struct SamaeTerminusAppIconThumbnail: View {
    let bundleID: String
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 9))
            } else {
                RoundedRectangle(cornerRadius: 9).fill(Color(white: 0.9))
                    .overlay(Image(systemName: "app.dashed").foregroundStyle(.secondary))
            }
        }
        .task(id: bundleID) {
            let img = await SamaeTerminusAppIconLoader.shared.icon(bundleID)
            if !Task.isCancelled { image = img }
        }
    }
}
