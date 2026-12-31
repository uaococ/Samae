// SPDX-License-Identifier: GPL-3.0-only
//
//  InstalledWallpapersView.swift  (hub)
//  The Wallpapers tab home. Links to the vendored Samae Studio suite:
//  Studio (create), Vault (your packs), Cloud (gallery), Installed (device),
//  Import (.tendies), System (PosterBoard status).
//

import SwiftUI

struct WallpapersHome: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"

    var body: some View {
        List {
            SamaeScrollablePageHeader(title: L("Wallpapers"))

            Section {
                NavigationLink { StudioHomeView().toolbar(.visible, for: .navigationBar) } label: {
                    row("wand.and.stars", .pink, L("Studio"), L("Create depth, morph & video wallpapers"))
                }
                NavigationLink { CloudGalleryView().toolbar(.visible, for: .navigationBar) } label: {
                    row("cloud.fill", .teal, L("Cloud"), L("Download wallpapers from the online gallery"))
                }
                NavigationLink { PosterTool().toolbar(.visible, for: .navigationBar) } label: {
                    row("square.and.arrow.down.fill", .blue, L("Import"), L("Add wallpaper packs from Files or the catalogue"))
                }
            } header: { Text(L("Create & Discover")) }
            .themedCard()

            Section {
                NavigationLink { VaultView().toolbar(.visible, for: .navigationBar) } label: {
                    row("sparkles.rectangle.stack.fill", .purple, L("Vault"), L("Preview and share saved wallpaper packs"))
                }
                NavigationLink { InstalledWallpapersView().toolbar(.visible, for: .navigationBar) } label: {
                    row("square.stack.3d.up.fill", .indigo, L("Installed Wallpapers"), L("Manage Lock Screen wallpapers on this device"))
                }
                NavigationLink { CarPlayWallpaperTool().toolbar(.visible, for: .navigationBar) } label: {
                    row("car.fill", .blue, L("CarPlay"), L("Replace the CarPlay wallpapers"))
                }
                NavigationLink { SystemStatusView().toolbar(.visible, for: .navigationBar) } label: {
                    row("cpu", .gray, L("System"), L("PosterBoard status & maintenance"))
                }
            } header: { Text(L("Manage Wallpapers")) }
            .themedCard()
        }
        .samaeHomeScreen()
    }

    @ViewBuilder private func row(_ icon: String, _ tint: Color, _ title: String, _ detail: String) -> some View {
        ToolRow(icon: icon, tint: tint, title: title, detail: detail)
    }
}
