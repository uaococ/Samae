//
//  TendiesDetailSheet.swift
//  Samae
//
//  X-Ray Inspector & quick actions sheet for any Vault wallpaper package (.tendies).
//

import SwiftUI
import UIKit

struct TendiesDetailSheet: View {
    let item: TendiesVaultItem
    @Environment(\.samaeInterfaceSize) private var interfaceSize
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.dismiss) private var dismiss

    @ObservedObject private var localization = SamaeLocalization.shared
    @ObservedObject private var vault = TendiesVaultStore.shared
    @ObservedObject private var bridge = PosterBoardBridge.shared

    @State private var report: TendiesInspectionReport?
    @State private var alertTitle = ""
    @State private var alertMessage = ""
    @State private var showAlert = false
    @State private var showOpenPB = false

    private var extensionSummaryText: String {
        let entries = item.resolvedDescriptorEntries
        var uniqueExts: [String] = []
        for extID in entries.map(\.extensionBundleID) where !uniqueExts.contains(extID) {
            uniqueExts.append(extID)
        }
        if uniqueExts.count > 1 {
            let hint = PosterBoardBridge.galleryDestinationHint(for: [item])
            return L("\(uniqueExts.count) 个扩展 · \(hint)")
        } else if let onlyExt = uniqueExts.first, !onlyExt.isEmpty {
            if let matched = PBExtensionTarget.allCases.first(where: { $0.extensionIdentifier == onlyExt }) {
                return matched.displayName
            }
            return PBProviderCatalog.sectionTitle(for: onlyExt)
        }
        return item.targetExtension.displayName
    }

    private var headerLayout: AnyLayout {
        if interfaceSize == .large || textSize >= .xLarge {
            return AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
        }
        return AnyLayout(HStackLayout(spacing: 14))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Header Card
                    headerLayout {
                        if let thumb = vault.thumbnailImage(for: item) {
                            Color.clear
                                .frame(width: 68, height: 142)
                                .overlay {
                                    Image(uiImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .clipped()
                        } else {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.accentColor.opacity(0.15))
                                .frame(width: 68, height: 142)
                                .overlay(Image(systemName: item.kind.symbol).font(.title2).foregroundStyle(Color.accentColor))
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: item.kind.symbol)
                                    .font(.caption.weight(.bold))
                                Text(item.kind.badgeText)
                                    .font(.caption.weight(.bold))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.accentColor.opacity(0.14), in: Capsule())
                            .foregroundStyle(Color.accentColor)

                            Text(item.title)
                                .font(.title3.weight(.bold))
                                .fixedSize(horizontal: false, vertical: true)

                            Text(item.subtitleSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)

                            Text(extensionSummaryText)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                    }
                    .padding(14)
                    .samaePanel(18)

                    // Primary Actions
                    VStack(spacing: 10) {
                        Button {
                            let res = bridge.applyTendiesItems([item])
                            if res.0 {
                                SamaeHaptics.notify(.success)
                                showOpenPB = true
                                let destinationHint = PosterBoardBridge.galleryDestinationHint(for: [item])
                                let entries = item.resolvedDescriptorEntries
                                let descrCount = max(1, entries.count)
                                let uniqueExtCount = Set(entries.map(\.extensionBundleID)).count
                                alertTitle = L("Applied to Lock Screen")
                                if uniqueExtCount > 1 {
                                    alertMessage = L("“\(item.title)”（\(uniqueExtCount) 个扩展中的 \(descrCount) 个壁纸）已注入 PosterBoard（不在“照片”中）。\n\n目标位置：\(destinationHint)。\n\n点击“立即刷新”（或上滑关闭 PosterBoard），然后长按锁屏 -> “+” 选择它。")
                                } else {
                                    alertMessage = L("“\(item.title)”已注入 PosterBoard（不在“照片”中）。\n\n目标位置：\(destinationHint)。\n\n点击“立即刷新”（或上滑关闭 PosterBoard），然后长按锁屏 -> “+” 选择它。")
                                }
                                showAlert = true
                            } else {
                                SamaeHaptics.notify(.error)
                                showOpenPB = false
                                alertTitle = L("Apply Incomplete")
                                alertMessage = res.1
                                showAlert = true
                            }
                        } label: {
                            Label(L("Apply This Wallpaper Now"), systemImage: "iphone.and.arrow.forward")
                                .font(.system(size: 16, weight: .bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .samaeActionSurface(14, prominent: true)
                        }
                        .buttonStyle(SamaeTapButtonStyle())

                        HStack(spacing: 10) {
                            Button {
                                do {
                                    let exported = try vault.exportTendiesFile(for: item)
                                    SamaeShare.presentShareSheet(for: exported)
                                } catch {
                                    showOpenPB = false
                                    alertTitle = L("Export Failed")
                                    alertMessage = error.localizedDescription
                                    showAlert = true
                                }
                            } label: {
                                Label(L("Share .tendies"), systemImage: "square.and.arrow.up")
                                    .font(.system(size: 14, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .samaeActionSurface(12)
                            }
                            .buttonStyle(SamaeTapButtonStyle())

                            Button {
                                if let exported = try? vault.exportTendiesFile(for: item) {
                                    SamaeShare.openInFilesApp(exported)
                                }
                            } label: {
                                Label(L("Show in Files"), systemImage: "folder")
                                    .font(.system(size: 14, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .samaeActionSurface(12)
                            }
                            .buttonStyle(SamaeTapButtonStyle())
                        }
                    }

                    // 120Hz Native Core Animation Interactive Preview
                    LiveCAPreviewView(item: item)

                    // CAML X-Ray Inspection Section
                    if let report {
                        VStack(alignment: .leading, spacing: 12) {
                            Label(L("CAML Architecture X-Ray"), systemImage: "cpu.fill")
                                .font(.headline)

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                                metricTile(
                                    label: L("Logical Canvas"),
                                    value: "\(report.canvasWidth)×\(report.canvasHeight)",
                                    icon: "aspectratio.fill"
                                )
                                metricTile(
                                    label: L("Package Size"),
                                    value: ByteCountFormatter.string(fromByteCount: report.packageSizeBytes, countStyle: .file),
                                    icon: "internaldrive.fill"
                                )
                                metricTile(
                                    label: L("CALayer Count"),
                                    value: "\(report.totalLayers)",
                                    icon: "square.3.layers.3d"
                                )
                                metricTile(
                                    label: L("Transitions / Anim"),
                                    value: "\(report.transitionCount) / \(report.animationCount)",
                                    icon: "waveform.path.ecg"
                                )
                                metricTile(
                                    label: L("Wallpaper Type"),
                                    value: report.wallpaperType,
                                    icon: "cube.transparent.fill"
                                )
                                metricTile(
                                    label: L("Clock Typography"),
                                    value: ClockFontStyle.from(posterKitIdentifier: report.clockFontIdentifier).title,
                                    icon: "textformat"
                                )
                            }

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                featureBadge(
                                    title: L("Clock Depth Layer"),
                                    active: report.hasFloatingDepth
                                )
                                featureBadge(
                                    title: L("CAEmitter Particles"),
                                    active: report.hasEmitterParticles
                                )
                                featureBadge(
                                    title: L("3D Gyro Parallax"),
                                    active: report.hasGyroParallax
                                )
                                featureBadge(
                                    title: L("Day/Night Dual"),
                                    active: report.isAppearanceAware
                                )
                            }

                            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                                featureBadge(
                                    title: L("iPhone 双屏"),
                                    active: report.hasDuoDualCanvas
                                )
                                featureBadge(
                                    title: L("Home Legibility Blur"),
                                    active: report.hasHomeLegibilityBlur
                                )
                            }

                            if !report.stateNames.isEmpty {
                                HStack(spacing: 6) {
                                    Text(L("LKState Machine:"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    ForEach(report.stateNames, id: \.self) { st in
                                        Text(st)
                                            .font(.caption2.weight(.bold))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(Color.green.opacity(0.15), in: Capsule())
                                            .foregroundStyle(.green)
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .samaePanel(16)

                        if !report.assetImages.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(L("Embedded Texture Assets"))
                                    .font(.headline)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 10) {
                                        ForEach(Array(report.assetImages.enumerated()), id: \.offset) { _, pair in
                                            VStack(spacing: 4) {
                                                Image(uiImage: pair.image)
                                                    .resizable()
                                                    .scaledToFit()
                                                    .frame(width: 88, height: 156)
                                                    .background(pair.name.hasPrefix("particle_") ? Color(white: 0.12) : Color.black.opacity(0.08))
                                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                Text(pair.name)
                                                    .font(.caption2.monospaced())
                                                    .foregroundStyle(.secondary)
                                                    .multilineTextAlignment(.center)
                                                    .fixedSize(horizontal: false, vertical: true)
                                                    .frame(width: 88)
                                            }
                                        }
                                    }
                                }
                            }
                            .padding(14)
                            .samaePanel(16)
                        }
                    } else {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .padding(.vertical, 24)
                    }

                    // Destructive Delete
                    Button(role: .destructive) {
                        vault.delete(item)
                        SamaeHaptics.impact(.medium)
                        dismiss()
                    } label: {
                        Label(L("Delete from Vault"), systemImage: "trash")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(SamaeTapButtonStyle())
                }
                .padding(16)
            }
            .samaeScreen()
            .navigationTitle(L("Package X-Ray"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(L("Done")) {
                        dismiss()
                    }
                }
            }
            .task(id: item.id) {
                report = nil
                let target = item
                let parsed = await Task.detached(priority: .userInitiated) {
                    TendiesVaultStore.inspectPackageFile(target)
                }.value
                guard !Task.isCancelled else { return }
                report = parsed
            }
            .resultBubble(flag: $showAlert, title: alertTitle, message: alertMessage,
                          when: !showOpenPB)
            .alert(alertTitle, isPresented: Binding(
                get: { showAlert && showOpenPB },
                set: { showAlert = $0 }
            )) {
                if showOpenPB {
                    Button(L("Respring Now to Reload (Recommended)")) {
                        bridge.triggerRespring()
                    }
                    Button(L("Open PosterBoard (Swipe Up to Close)")) {
                        SamaeShare.openPosterBoardApp()
                    }
                }
                Button(L("Later"), role: .cancel) {}
            } message: {
                Text(alertMessage)
            }
            .resultBubbleOverlay()
        }
    }

    private func metricTile(label: String, value: String, icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 28, height: 28)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.subheadline.weight(.bold))
            }
            Spacer()
        }
        .padding(10)
        .samaePanel(12)
    }

    private func featureBadge(title: String, active: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: active ? "checkmark.circle.fill" : "minus.circle")
                .font(.caption)
            Text(title)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background((active ? Color.green : Color.secondary).opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .foregroundStyle(active ? .green : .secondary)
    }
}
