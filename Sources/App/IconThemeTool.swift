// SPDX-License-Identifier: GPL-3.0-only
//
//  IconThemeTool.swift
//  Icon themes replace real app icons through Terminus. Existing WebClip
//  records from older versions can still be restored here.
//

import SwiftUI
import UIKit

struct IconThemeTool: View {
    @EnvironmentObject private var model: IconThemeModel
    @EnvironmentObject private var app: AppModel
    @State private var confirmRestoreAll = false
    @State private var showThemes = false
    @State private var showSileoThemes = false
    @State private var showFolder = false
    @State private var importError: String?
    @AppStorage("Samae.skipClockTheme") private var skipClock = true
    @AppStorage("Samae.skipCalendarTheme") private var skipCalendar = true

    var body: some View {
        List {

            Section(L("Themes")) {
                Button {
                    showThemes = true
                } label: {
                    ToolRow(icon: "square.grid.2x2.fill", tint: .purple, title: L("Browse icon themes"),
                            detail: L("Explore online themes and saved copies"))
                }
                .buttonStyle(.plain)
                .disabled(model.busy)

                Button {
                    showFolder = true
                } label: {
                    ToolRow(icon: "folder.fill", tint: .blue, title: L("Import theme from a folder"),
                            detail: L("Use a folder of app icons from Files"))
                }
                .buttonStyle(.plain)
                .disabled(model.busy)

                Button {
                    showSileoThemes = true
                } label: {
                    ToolRow(icon: "shippingbox.fill", tint: .indigo, title: L("Browse Sileo theme packages"),
                            detail: L("Download .theme packages or install a .deb file"))
                }
                .buttonStyle(.plain)
                .disabled(model.busy)

            }
            .themedCard()

            Section {
                NavigationLink {
                    SamaeTerminusAppIconTool()
                } label: {
                    ToolRow(icon: "app.badge.checkmark", tint: .pink,
                            title: L("Real App Icon"),
                            detail: L("Replace an app's actual Home Screen icon through Terminus"))
                }
                .disabled(model.busy)
            } header: {
                Text(L("Advanced"))
            } footer: {
                Text(L("Real App Icon rebuilds the app's Assets.car instead of creating a themed copy. It needs Terminus and an app whose icon is stored in its asset catalog."))
            }
            .themedCard()

            Section {
                Toggle(L("Skip Clock"), isOn: $skipClock)
                Toggle(L("Skip Calendar"), isOn: $skipCalendar)
            } header: {
                Text(L("Leave These Apps Alone"))
            } footer: {
                Text(L("Clock and Calendar animate their icons (seconds hand, today\u{2019}s date). Theming them freezes that, so they are skipped by default."))
            }
            .themedCard()

            if !model.records.isEmpty {
                Section(L("Themed Icons")) {
                    ForEach(model.records) { rec in
                        SamaeAppRow(name: rec.title, detail: rec.bundleID) {
                            IconThumb(data: IconThemeStore.shared.thumbnailData(for: rec), size: 46)
                        } accessory: {
                            Button(L("Restore"), role: .destructive) {
                                Task { await model.restore(rec) }
                            }
                            .buttonStyle(SamaeActionStyle())
                            .controlSize(.small)
                            .disabled(model.busy)
                        }
                    }
                }
                .themedCard()
            }

            if !model.records.isEmpty {
                Section {
                    Button(L("Remove custom icons and keep current layout")) {
                        confirmRestoreAll = true
                    }
                    .disabled(model.busy)
                }
                .themedCard()
            }

        }
        .navigationTitle(L("Icon Themes"))
        .samaeScreen()
        .task { await model.refreshApps() }
        .sheet(isPresented: $showThemes) {
            ThemeRepoBrowser(kind: .icon, onIcons: { imported in
                Task { await model.applyBatch(imported, hideOriginal: true) }
            })
        }
        .sheet(isPresented: $showSileoThemes) {
            SileoRepoBrowser(kind: .theme) { url in
                showSileoThemes = false
                readFolder(url)
            }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $showFolder) {
            ThemeFolderPicker { url in readFolder(url) }
                .ignoresSafeArea()
        }
        .resultBubble(message: Binding(get: { importError }, set: { importError = $0 }), title: L("Import Failed"))
        .overlay { if model.busy { BusyOverlay(title: model.busyTitle, log: model.log) } }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .resultBubble(message: Binding(get: { model.alertMessage }, set: { model.alertMessage = $0 }), when: !model.offerRespring)
        .alert(Brand.name, isPresented: Binding(
            get: { model.alertMessage != nil && model.offerRespring },
            set: { if !$0 { model.alertMessage = nil; model.offerRespring = false } }
        )) {
            Button(L("Refresh SpringBoard")) {
                model.alertMessage = nil
                model.offerRespring = false
                app.respring()
            }
            Button(L("Later"), role: .cancel) {
                model.alertMessage = nil
                model.offerRespring = false
            }

        } message: {
            Text(model.alertMessage ?? "")
        }
        .background(
            Color.clear.alert(L("Restore all custom icons?"), isPresented: $confirmRestoreAll) {
                Button(L("Restore"), role: .destructive) {
                    Task { await model.restoreAll() }
                }
                Button(L("Cancel"), role: .cancel) {}
            } message: {
                Text(L("Remove only custom icons and keep your current Home Screen layout?"))
            }
        )
    }

    private func readFolder(_ url: URL) {
        importError = nil
        Task {
            do {
                let icons = try await Task.detached(priority: .userInitiated) {
                    try IconThemeRepo.icons(fromFolder: url)
                }.value
                await model.applyBatch(icons, hideOriginal: true)
            } catch {
                importError = error.localizedDescription
            }
        }
    }

}

struct IconThumb: View {
    let data: Data?
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color(uiColor: .secondarySystemFill))
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "app").foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

