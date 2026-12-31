// SPDX-License-Identifier: GPL-3.0-only
//
//  AppsView.swift
//  Apps tab: per-app badges, sounds, launch art and hidden app options.
//

import SwiftUI

struct AppsView: View {
    var body: some View {
        SamaeCategoryList(
            titleKey: "Apps",
            entries: [
                SamaeToolEntry(icon: "app.badge", tint: .red,
                    title: L("App Badges"), detail: L("Customize or clear Home Screen red badges"),
                    destination: AnyView(BadgeTool())),
                SamaeToolEntry(icon: "gearshape", tint: .gray,
                    title: L("Settings"), detail: L("Hidden Settings app options"),
                    destination: AnyView(SpringBoardTool(domains: [.preferences], titleKey: "Settings", onlyGroups: ["Settings"], flatGroups: true))),
                SamaeToolEntry(icon: "phone.fill", tint: .green,
                    title: L("Phone"), detail: L("Hidden Phone app options"),
                    destination: AnyView(SpringBoardTool(domains: [.globalPreferences, .mobilePhone, .coreTelephony, .telephonyUtilities, .telephonyPreferences, .cameraCapture, .callHistory], titleKey: "Phone", onlyGroups: ["Phone", "Call History"], flatGroups: true))),
                SamaeToolEntry(icon: "photo.stack", tint: .yellow,
                    title: L("Photos"), detail: L("Hidden Photos app options"),
                    destination: AnyView(SpringBoardTool(domains: [.mobileSlideshow, .preferences], titleKey: "Photos", onlyGroups: ["Photos"], flatGroups: true))),
                SamaeToolEntry(icon: "photo.on.rectangle", tint: .pink,
                    title: L("App Launch Images"), detail: L("Replace per-app launch artwork"),
                    destination: AnyView(LaunchImagesView())),
                SamaeToolEntry(icon: "speaker.wave.2", tint: .teal,
                    title: L("App Sound Files"), detail: L("Replace per-app bundled sounds"),
                    destination: AnyView(AppSoundsView())),
                SamaeToolEntry(icon: "tray.full.fill", tint: .teal,
                    title: L("App Caches"), detail: L("Scan and clear cached files by app"),
                    destination: AnyView(AppCachesView())),
            ])
    }
}
