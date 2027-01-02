// SPDX-License-Identifier: GPL-3.0-only
//
//  ToolsView.swift
//  The Tools home: a grouped sections, and shared glass styling.
//

import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct ToolsView: View {
    @EnvironmentObject private var model: AppModel

    /// A single navigable tool row, held as data with a consistent appearance.
    private struct ToolDef: Identifiable {
        // The icon alone is not
        // a row identity: SwiftUI then reuses one row for both and can hide
        // the other. Use the complete visible content instead.
        var id: String { "\(icon)|\(title)|\(detail)" }
        let icon: String
        let tint: Color
        let title: String
        let detail: String
        let destination: AnyView
        var enabled: Bool = true
    }

    private struct ToolGroup: Identifiable {
        var id: String { title }
        let title: String
        let tools: [ToolDef]
    }

    // MARK: Catalog

    private var groups: [ToolGroup] {
        [
            ToolGroup(title: L("App Tweaks"), tools: [
                ToolDef(icon: "lock.open.display", tint: .blue,
                        title: L("App Decrypt"),
                        detail: L("Make an unsigned decrypted IPA of an installed app"),
                        destination: AnyView(SamaeAppDecryptTool())),
                ToolDef(icon: "app.badge.checkmark", tint: .green,
                        title: L("3 App Bypass"), detail: L("Remove the free-profile 3 app limit marker"),
                        destination: AnyView(ThreeAppBypassTool())),
                ToolDef(icon: "square.grid.2x2.fill", tint: .purple,
                        title: L("System Apps"), detail: L("Open hidden apps or add them to the Home Screen"),
                        destination: AnyView(SystemAppsTool())),
                ToolDef(icon: "photo.on.rectangle", tint: .pink,
                        title: L("App Launch Images"), detail: L("Replace per-app launch artwork"),
                        destination: AnyView(LaunchImagesView())),
                ToolDef(icon: "speaker.wave.2", tint: .teal,
                        title: L("App Sound Files"), detail: L("Replace per-app bundled sounds"),
                        destination: AnyView(AppSoundsView())),
                ToolDef(icon: "creditcard.fill", tint: .green,
                        title: L("Wallet Card Face"), detail: L("Replace Wallet pass artwork"),
                        destination: AnyView(WalletCardTool())),
            ]),
            ToolGroup(title: L("System Tweaks"), tools: [
                ToolDef(icon: "cpu", tint: .mint,
                        title: L("MobileGestalt"), detail: L("Device capability flags"),
                        destination: AnyView(GestaltView())),
                ToolDef(icon: "app.badge", tint: .purple,
                        title: L("Shortcut Options"), detail: L("Shortcut banners and App Clip flags"),
                        destination: AnyView(ShortcutOptionsTool())),
            ]),
            ToolGroup(title: L("Maintenance"), tools: [
                ToolDef(icon: "waveform.path.ecg.rectangle", tint: .teal,
                        title: L("Process Viewer"),
                        detail: L("Userspace process list and live telemetry"),
                        destination: AnyView(SamaeProcessViewerTool())),
                ToolDef(icon: "trash", tint: .gray,
                        title: L("System Caches"), detail: L("Free space from system cache folders"),
                        destination: AnyView(SystemCachesView())),
                ToolDef(icon: "tray.full.fill", tint: .teal,
                        title: L("App Caches"), detail: L("Scan and clear cached files by app"),
                        destination: AnyView(AppCachesView())),
            ]),
        ]
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ tool: ToolDef) -> some View {
        if tool.enabled {
            NavigationLink {
                tool.destination.toolbar(.visible, for: .navigationBar)
            } label: {
                ToolRow(icon: tool.icon, tint: tool.tint, title: tool.title, detail: tool.detail)
            }
            .themedCard()
        } else {
            ToolRow(icon: tool.icon, tint: tool.tint, title: tool.title, detail: tool.detail)
                .opacity(0.4)
                .themedCard()
                .allowsHitTesting(false)
        }
    }

    // MARK: Body

    var body: some View {
        List {
            SamaeHomePageHeader(title: L("Tools"))
            ForEach(groups) { group in
                if !group.tools.isEmpty {
                    Section(L(group.title)) {
                        ForEach(group.tools) { row($0) }
                    }
                }
            }
            Section {
                Button { model.confirmRespring(title: "确认刷新 SpringBoard？") } label: {
                    ToolRow(icon: "arrow.triangle.2.circlepath", tint: .purple,
                            title: L("Refresh SpringBoard"),
                            detail: L("Reload the home screen to apply system changes"))
                }
                .themedCard()
            }
        }
        .samaeHomeScreen()
    }
}

struct ToolRow: View {
    let icon: String
    let tint: Color
    let title: String
    let detail: String
    var asset: String? = nil
    @Environment(\.samaeInterfaceSize) private var interfaceSize

    var body: some View {
        HStack(spacing: interfaceSize.points(12)) {
            SamaeIconBadge(icon: icon, tint: tint, asset: asset)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if !detail.isEmpty {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, interfaceSize.points(5))
        .frame(minHeight: max(44, interfaceSize.points(50)))
        .contentShape(Rectangle())
    }
}

struct SamaeIconBadge: View {
    let icon: String
    let tint: Color // Kept for existing call sites; option-row icons are intentionally monochrome.
    var size: CGFloat = 42
    var asset: String? = nil
    @Environment(\.samaeInterfaceSize) private var interfaceSize

    private var badgeSize: CGFloat { interfaceSize.points(size) }

    var body: some View {
        let cornerRadius = badgeSize * 0.27
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        symbol
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(Color.black)
            .background(Color.white, in: shape)
            .overlay(shape.stroke(Color.black.opacity(0.09), lineWidth: 0.75))
            .accessibilityHidden(true)
    }

    private var symbol: some View {
        Group {
            if let asset {
                Image(asset).renderingMode(.template).resizable().scaledToFit()
                    .frame(width: badgeSize * 0.43, height: badgeSize * 0.43)
            } else {
                Image(systemName: icon)
                    .font(.system(size: badgeSize * 0.43, weight: .semibold))
                    .symbolRenderingMode(.monochrome)
            }
        }
        .frame(width: badgeSize, height: badgeSize)
    }
}

