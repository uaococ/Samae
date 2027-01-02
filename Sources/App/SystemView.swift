// SPDX-License-Identifier: GPL-3.0-only
//
//  SystemView.swift
//  System tab: UIKit, status bar, control center, OTA, call tones,
//  MobileGestalt, shortcuts, and more settings last.
//

import SwiftUI

struct SystemView: View {
    var body: some View {
        SamaeCategoryList(
            titleKey: "System",
            entries: [
                SamaeToolEntry(icon: "square.on.square.dashed", tint: .blue,
                    title: L("UIKit"), detail: L("Interface options for all apps or one app"),
                    destination: AnyView(UIKitTool())),
                SamaeToolEntry(icon: "cellularbars", tint: .blue,
                    title: L("Status Bar"), detail: L("Carrier, battery and bars (dual-SIM)"),
                    destination: AnyView(StatusBarTool())),
                SamaeToolEntry(icon: "switch.2", tint: .teal,
                    title: L("Control Center"), detail: L("Arrange controls, use presets, and adjust module options"),
                    destination: AnyView(ControlCenterTool())),
                SamaeToolEntry(icon: "arrow.down.circle.dotted", tint: .orange,
                    title: L("OTA Update"), detail: L("Block or restore iOS software updates"),
                    destination: AnyView(OTATool())),
                SamaeToolEntry(icon: "phone.badge.waveform", tint: .orange,
                    title: L("Call Recording Tones"), detail: L("Silence the disclosure beeps"),
                    destination: AnyView(CallToneTool())),
                SamaeToolEntry(icon: "cpu", tint: .mint,
                    title: L("MobileGestalt"), detail: L("Device capability flags"),
                    destination: AnyView(GestaltView())),
                SamaeToolEntry(icon: "app.badge", tint: .purple,
                    title: L("Shortcut Options"), detail: L("Shortcut banners and App Clip flags"),
                    destination: AnyView(ShortcutOptionsTool())),
                SamaeToolEntry(icon: "switch.2", tint: .indigo,
                    title: L("More Settings"), detail: L("System hidden toggles"),
                    destination: AnyView(SpringBoardTool(domains: [.globalPreferences, .camera, .sharingd, .coreAnimation, .safari, .pasteboard, .accessibility, .coreMotion, .appStore, .backboardd, .wifiUI, .tapToRadar, .wifiApp, .chronod], titleKey: "More Settings", hiddenGroups: Set(["Liquid Glass", "Glass Debug", "Status Bar", "Home Screen", "Apple TV Profile"]).union(ControlCenterPreferences.groups)))),
            ])
    }
}
