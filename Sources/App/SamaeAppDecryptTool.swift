// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeAppDecryptTool.swift
//  Samae
//
//  Modern picker, progress sheet, and IPA library for App Decrypt.

import SwiftUI
import UIKit

struct SamaeAppDecryptTool: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @StateObject private var model = SamaeAppDecryptModel()
    @State private var query = ""
    @State private var section = 0
    @State private var pendingApp: SamaeDecryptApp?
    @State private var showOperationSheet = false

    private var searchText: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var visibleApps: [SamaeDecryptApp] {
        guard !searchText.isEmpty else { return model.apps }
        return model.apps.filter {
            $0.name.lowercased().contains(searchText) ||
            $0.bundleID.lowercased().contains(searchText)
        }
    }

    private var visibleIPAs: [SamaeDecryptIPA] {
        guard !searchText.isEmpty else { return model.ipas }
        return model.ipas.filter { $0.name.lowercased().contains(searchText) }
    }

    var body: some View {
        List {

            if !app.isTerminusUser {
                SamaeTerminusAccessNotice(isActive: false)
            }

            if model.available == false, !model.availabilityReason.isEmpty {
                Section {
                    ToolRow(icon: "exclamationmark.triangle.fill", tint: .orange,
                            title: L("Not Available"),
                            detail: model.availabilityReason)
                }
                .themedCard()
            }

            Section {
                Label(L("Installed App Store apps only"), systemImage: "lock.shield")
                Label(L("The main app and its loaded frameworks are decrypted. Extensions and Watch apps that aren't loaded are left out."), systemImage: "puzzlepiece.extension")
                Label(L("The IPA is unsigned. Re-sign it before installing."), systemImage: "signature")
                Label(L("Keep Samae open while the decrypt runs. It can take several minutes and can't be cancelled once started."), systemImage: "exclamationmark.triangle")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .themedCard()

            Section {
                Picker("", selection: $section) {
                    Text(L("Apps")).tag(0)
                    Text(L("IPAs")).tag(1)
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
            }

            if section == 0 {
                appSection
            } else {
                ipaSection
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text(L("Search apps or IPAs")))
        .navigationTitle(L("App Decrypt"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .overlay {
            if model.loadingApps {
                BusyOverlay(title: L("Finding installed apps…"), log: [])
            }
        }
        .task { await model.load() }
        .refreshable { await model.load() }
        .alert(L("Decrypt this app?"), isPresented: Binding(
            get: { pendingApp != nil },
            set: { if !$0 { pendingApp = nil } }
        )) {
            Button(L("Decrypt")) {
                guard let target = pendingApp else { return }
                pendingApp = nil
                model.begin(target)
                showOperationSheet = true
                Task { await model.run(target) }
            }
            Button(L("Cancel"), role: .cancel) { pendingApp = nil }
        } message: {
            Text(pendingMessage)
        }
        .sheet(isPresented: $showOperationSheet) {
            SamaeAppDecryptSheet(model: model) {
                showOperationSheet = false
                model.clearOperation()
            }
        }
    }

    private var pendingMessage: String {
        guard let target = pendingApp else { return "" }
        var lines = [
            String(format: L("%@ (%@)"), target.name, target.version.isEmpty ? L("unknown version") : target.version),
            target.bundleID,
            L("Samae will save an unsigned decrypted IPA in Documents/Decrypted. The app may be opened in the background. Keep Samae open and don't lock the screen."),
            L("Only decrypt apps you own or are legally permitted to analyze."),
        ]
        if !model.available, !model.availabilityReason.isEmpty {
            lines.append(model.availabilityReason)
        }
        return lines.joined(separator: "\n\n")
    }

    @ViewBuilder
    private var appSection: some View {
        if let error = model.listError {
            Section {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                Button {
                    Task { await model.load() }
                } label: {
                    Label(L("Try Again"), systemImage: "arrow.clockwise")
                }
            }
            .themedCard()
        } else if visibleApps.isEmpty {
            Section {
                if model.loadingApps {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(L("Finding installed apps…"))
                    }
                } else if !searchText.isEmpty {
                    Text(L("No installed app matches the search."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(L("No eligible App Store apps found"), systemImage: "shippingbox")
                            .font(.headline)
                        Text(L("App Decrypt lists installed apps that have FairPlay data (SC_Info). Sideloaded apps and apps without it are excluded."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .themedCard()
        } else {
            Section {
                ForEach(visibleApps) { target in
                    Button {
                        guard model.available, app.isTerminusUser else { return }
                        pendingApp = target
                    } label: {
                        HStack(spacing: 12) {
                            AppIconView(bundleID: target.bundleID, name: target.name, size: 46)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(target.name)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.primary)
                                Text(target.bundleID)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Text(target.version.isEmpty ? L("Version unknown") : String(format: L("Version %@"), target.version))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 6)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(model.busy || !model.available || !app.isTerminusUser)
                }
            } header: {
                Text(L("Installed Apps"))
            } footer: {
                Text(L("Only apps with FairPlay data are listed. Apps that are already running can be selected too."))
            }
            .themedCard()
        }
    }

    @ViewBuilder
    private var ipaSection: some View {
        if visibleIPAs.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Label(L("No decrypted IPAs yet"), systemImage: "doc.zipper")
                        .font(.headline)
                    Text(L("Finished IPAs appear here. Share one with the button, or delete it with a swipe."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .themedCard()
        } else {
            Section {
                ForEach(visibleIPAs) { ipa in
                    HStack(spacing: 12) {
                        Image(systemName: "doc.zipper")
                            .font(.title3)
                            .foregroundStyle(.blue)
                            .frame(width: 36, height: 36)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(ipa.name)
                                .font(.callout.weight(.medium))
                                .lineLimit(2)
                                .minimumScaleFactor(0.85)
                            Text("\(ByteCountFormatter.string(fromByteCount: Int64(ipa.size), countStyle: .file)) · \(ipa.modified.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        ShareLink(item: ipa.url) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.body.weight(.semibold))
                                .frame(width: 36, height: 36)
                        }
                        .accessibilityLabel(L("Share IPA"))
                        .disabled(model.busy)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            Task { await model.deleteIPA(ipa) }
                        } label: {
                            Label(L("Delete"), systemImage: "trash")
                        }
                        .disabled(model.busy)
                    }
                }
            } header: {
                Text(L("Decrypted IPAs"))
            } footer: {
                Text(L("Stored in Samae's Documents/Decrypted folder. These IPAs are unsigned."))
            }
            .themedCard()
        }
    }
}

private struct SamaeAppDecryptSheet: View {
    @ObservedObject var model: SamaeAppDecryptModel
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                if model.busy {
                    progressView
                } else if let url = model.resultURL {
                    successView(url)
                } else {
                    failureView
                }
            }
            .navigationTitle(model.busy ? L("Decrypting") : model.resultURL != nil ? L("IPA Ready") : L("Couldn't Decrypt"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !model.busy {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(L("Done")) { onDone() }
                    }
                }
            }
        }
        .interactiveDismissDisabled(model.busy)
    }

    private var progressView: some View {
        List {
            Section {
                VStack(spacing: 14) {
                    ZStack {
                        Circle().fill(Color.blue.opacity(0.12)).frame(width: 76, height: 76)
                        Image(systemName: "lock.open.display")
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(.blue)
                    }
                    Text(model.phaseTitle.isEmpty ? L("Preparing") : model.phaseTitle)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    if model.fraction <= 0 {
                        ProgressView()
                    } else {
                        ProgressView(value: model.fraction)
                            .progressViewStyle(.linear)
                            .tint(.blue)
                        Text("\(Int((model.fraction * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if !model.detail.isEmpty {
                        Text(model.detail)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .truncationMode(.middle)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
            }
            Section {
                Label(L("Keep Samae open and don't lock the screen."), systemImage: "exclamationmark.triangle")
                Label(L("Decryption can take several minutes for a large app."), systemImage: "clock")
                Label(L("This operation can't be cancelled safely once started."), systemImage: "nosign")
                Label(L("Force-quitting Samae during the decrypt can freeze SpringBoard until the device restarts."), systemImage: "exclamationmark.octagon")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }

    private func successView(_ url: URL) -> some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 54))
                        .foregroundStyle(.green)
                    Text(L("IPA Ready"))
                        .font(.title3.weight(.semibold))
                    Text(url.lastPathComponent)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            if let warning = model.warning, !warning.isEmpty {
                Section {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } header: {
                    Text(L("Left Out"))
                }
            }
            Section {
                Label(L("This IPA is unsigned. Re-sign it before trying to install it."), systemImage: "signature")
                Label(L("Extensions and Watch apps that weren't loaded are not included. Frameworks that weren't loaded cause the decrypt to fail."), systemImage: "puzzlepiece.extension")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            Section {
                ShareLink(item: url) {
                    Label(L("Share IPA"), systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SamaeActionStyle(prominent: true))
            }
        }
    }

    private var failureView: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: "xmark.octagon.fill")
                        .font(.system(size: 50))
                        .foregroundStyle(.red)
                    Text(model.errorMessage ?? L("App Decrypt didn't finish."))
                        .font(.callout)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            Section {
                Label(L("The Terminus SpringBoard session may have been used. Reopen Samae before trying another SpringBoard tool."), systemImage: "arrow.counterclockwise.circle")
                Label(L("A failed or incomplete session never leaves Samae running a second decrypt in the same process."), systemImage: "checkmark.shield")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
    }
}
