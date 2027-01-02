// SPDX-License-Identifier: GPL-3.0-only
//
//  ThemesView.swift
//  Themes tab: fonts, home screen, wallpapers, icon/passcode/dialer artwork.
//

import SwiftUI

struct ThemesView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        SamaeCategoryList(
            titleKey: "Themes",
            entries: [
                SamaeToolEntry(icon: "textformat", tint: .purple,
                    title: L("Fonts"), detail: L("Store, system fonts, packs, clock and keyboard options"),
                    destination: AnyView(FontsHubView())),
                SamaeToolEntry(icon: "square.grid.3x3.fill", tint: .indigo,
                    title: L("Layout & Sorting"), detail: L("Sort Home Screen pages with a preview"),
                    destination: AnyView(HomeScreenLayoutTool())),
                SamaeToolEntry(icon: "square.grid.2x2", tint: .blue,
                    title: L("Home Screen Options"), detail: L("Large icons, Live Icons, dimming, dock App Library"),
                    destination: AnyView(HomeScreenOptionsTool())),
                SamaeToolEntry(icon: "rectangle.bottomthird.inset.filled", tint: .blue,
                    title: L("5 App Dock"), detail: L("Put five icons in the Dock"),
                    destination: AnyView(SamaeTerminusSpringBoardTweakTool(kind: .fiveAppDock))),
                SamaeToolEntry(icon: "eye.slash", tint: .pink,
                    title: L("Hide Labels"), detail: L("Hide the labels under Home Screen icons"),
                    destination: AnyView(SamaeTerminusSpringBoardTweakTool(kind: .hideLabels))),
                SamaeToolEntry(icon: "cube.transparent", tint: .purple,
                    title: L("Cylinder"), detail: L("3D Home Screen page effects"),
                    destination: AnyView(SamaeTerminusCylinderTool())),
                SamaeToolEntry(icon: "photo.stack.fill", tint: .pink,
                    title: L("Wallpapers"), detail: L("Create, download and manage wallpapers"),
                    destination: AnyView(WallpapersHome())),
                SamaeToolEntry(icon: "app.badge.checkmark", tint: .pink,
                    title: L("Icon Themes"), detail: L("App icons, real icons and Home Screen presets"),
                    destination: AnyView(IconThemeTool())),
                SamaeToolEntry(icon: "circle.grid.3x3.fill", tint: .purple,
                    title: L("Passcode Theme"), detail: L("Customize system passcode key artwork"),
                    destination: AnyView(LockScreenTool(refreshSpringBoard: { model.respring() }))),
                SamaeToolEntry(icon: "circle.grid.cross.fill", tint: .green,
                    title: L("Dialer Theme"), detail: L("Replace the Phone dialpad key artwork"),
                    destination: AnyView(DialerThemeTool())),
            ])
    }
}
