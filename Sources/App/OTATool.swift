// SPDX-License-Identifier: GPL-3.0-only
//
//  OTATool.swift
//  Block or restore iOS OTA (over-the-air) software updates.
//

import SwiftUI

@MainActor
final class OTAModel: ObservableObject {
    @Published var wantBlock = false
    @Published var useGestalt = false
    @Published var prefsBlocked = false
    @Published var gestaltBlocked = false
    @Published var wantTVProfile = false
    @Published var tvProfileBlocked = false
    @Published var busy = false
    @Published var alert: String?

    func load() async {
        let p = await Task.detached { OTAStore.isPrefsBlocked }.value
        let g = await Task.detached { OTAStore.isGestaltBlocked }.value
        prefsBlocked = p
        gestaltBlocked = g
        wantBlock = p
        useGestalt = g || (MGCompat.isSupported && p)
        let tv = await Task.detached { OTAStore.isTVProfileBlocked }.value
        tvProfileBlocked = tv
        wantTVProfile = tv
    }

    func apply() async {
        guard !busy else { return }
        busy = true
        let block = wantBlock, mg = useGestalt
        let tv = wantTVProfile, tvWas = tvProfileBlocked
        let result: Result<(Bool, Bool, Bool?), Error> = await Task.detached(priority: .userInitiated) {
            do {
                let log: (String) -> Void = { SamaeLog.shared.append("[ota] " + $0) }
                let pg = block ? try OTAStore.block(useGestalt: mg, log: log)
                               : try OTAStore.unblock(useGestalt: mg, log: log)
                var tvOK: Bool? = nil
                if tv != tvWas { tvOK = try OTAStore.applyTVProfile(tv, log: log) }
                return .success((pg.0, pg.1, tvOK))
            } catch {
                return .failure(error)
            }
        }.value
        busy = false
        switch result {
        case .success(let (p, g, tvOK)):
            var lines: [String] = []
            if block {
                lines.append(p ? (g ? L("OTA updates are now blocked. Preference plists and MobileGestalt flags are set.")
                                    : L("OTA preference plists are set."))
                                : L("The preference change didn't stick."))
            } else {
                lines.append(L("OTA block cleared."))
            }
            if let tvOK {
                lines.append(tv ? (tvOK ? L("Apple TV profile applied.") : L("The Apple TV profile didn't stick."))
                                 : L("Apple TV profile removed."))
            }
            lines.append(L("Respring to apply."))
            alert = lines.joined(separator: " ")
        case .failure(let e):
            alert = L("Couldn't apply: ") + "\(e.localizedDescription)"
        }
        await load()
    }
}

struct OTATool: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @StateObject private var model = OTAModel()

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title3).foregroundStyle(.orange)
                        Text(L("Block OTA software updates"))
                            .font(.headline)
                    }
                    Text(L("Prevents iOS from offering over-the-air updates. Writes SUQueryCustomerBuilds to the two Software Update preference plists, and (on supported iOS) sets the three MobileGestalt internal flags so iOS queries internal Apple catalogs that don't ship signed OTAs. Does not stop updating through iTunes/Finder or IPSW — only OTA."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            .themedCard()

            Section {
                Toggle(L("Block OTA updates"), isOn: $model.wantBlock)
                    .disabled(model.busy)
            } footer: {
                Text(L("Affects com.apple.softwareupdateservicesd.plist and com.apple.MobileSoftwareUpdate.plist."))
                    .font(.footnote)
            }
            .themedCard()

            Section {
                Toggle(L("Also use MobileGestalt"), isOn: $model.useGestalt)
                    .disabled(model.busy || !MGCompat.isSupported)
                if !MGCompat.isSupported {
                    Label(L("MobileGestalt layer: only supported on iOS 26.0 – 27.4 beta 1."),
                          systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text(L("MobileGestalt layer"))
            } footer: {
                Text(L("Sets InternalBuild, InternalInstall and InternalSettings flags in the device-capability cache. Respring after applying this layer. A backup is captured automatically before the first change — use the MobileGestalt tool's Restore if anything goes wrong."))
                    .font(.footnote)
            }
            .themedCard()

            Section {
                Toggle(L("Block with Apple TV profile"), isOn: $model.wantTVProfile)
                    .disabled(model.busy)
            } header: {
                Text(L("Apple TV profile"))
            } footer: {
                Text(L("Points MobileAsset at a tvOS seed catalogue (with the matching seed and audience keys) so iOS finds no applicable update — the Apple TV beta-profile trick. Writes com.apple.MobileAsset, com.apple.seeding, com.apple.appleseed.FeedbackAssistant and .GlobalPreferences. OTA only."))
                    .font(.footnote)
            }
            .themedCard()

            Section {
                HStack {
                    Text(L("Preference plists"))
                    Spacer()
                    Image(systemName: model.prefsBlocked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(model.prefsBlocked ? .green : .secondary)
                }
                HStack {
                    Text(L("MobileGestalt"))
                    Spacer()
                    Image(systemName: model.gestaltBlocked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(model.gestaltBlocked ? .green : .secondary)
                }
                HStack {
                    Text(L("Apple TV profile"))
                    Spacer()
                    Image(systemName: model.tvProfileBlocked ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(model.tvProfileBlocked ? .green : .secondary)
                }
            } header: {
                Text(L("Current status"))
            }
            .themedCard()
        }
        .navigationTitle(L("OTA Update"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Apply")) { Task { await model.apply() } }
                    .buttonStyle(.plain)
                    .fontWeight(.semibold)
                    .disabled(model.busy)
            }
        }
        .overlay { if model.busy { BusyOverlay(title: L("Applying…"), log: []) } }
        .task { await model.load() }
        .alert(L("OTA Update"), isPresented: Binding(
            get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }
        )) {
            Button(L("OK")) { model.alert = nil }
        } message: {
            Text(model.alert ?? "")
        }
    }
}
