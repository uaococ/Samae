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
                SamaeToolEntry(icon: "shippingbox.fill", tint: .blue,
                    title: L("Theme and Font Sources"), detail: L("Download and apply fonts and manage sources"),
                    destination: AnyView(SourcesView())),
                SamaeToolEntry(icon: "textformat", tint: .purple,
                    title: L("Fonts"), detail: L("Replace system fonts"),
                    destination: AnyView(SamaeTerminusSystemFontTool())),
                SamaeToolEntry(icon: "square.grid.2x2", tint: .blue,
                    title: L("Home Screen Options"), detail: L("Large icons, Live Icons, dimming, dock App Library"),
                    destination: AnyView(HomeScreenOptionsTool())),
                SamaeToolEntry(icon: "cube.transparent", tint: .purple,
                    title: L("Cylinder"), detail: L("3D Home Screen page effects"),
                    destination: AnyView(SamaeTerminusCylinderTool())),
                SamaeToolEntry(icon: "photo.stack.fill", tint: .pink,
                    title: L("Wallpapers"), detail: L("Create, download and manage wallpapers"),
                    destination: AnyView(WallpapersHome())),
                SamaeToolEntry(icon: "app.badge.checkmark", tint: .pink,
                    title: L("Icon Themes"), detail: L("Replace real app icons"),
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
