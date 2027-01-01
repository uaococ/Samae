// SPDX-License-Identifier: GPL-3.0-only
//
//  OTATool.swift
//  Block or restore iOS OTA (over-the-air) software updates.
//
//  Two layers, staged with toggles and saved together on Apply:
//    1) Preference plists (OTAStore): SUQueryCustomerBuilds=NO in the two
//       Software Update preference plists.
//    2) Apple TV profile (OTAStore): MobileAsset points at a tvOS seed.
//

import SwiftUI

@MainActor
final class OTAModel: ObservableObject {
    @Published var wantBlock = false
    @Published var prefsBlocked = false
    @Published var wantTVProfile = false
    @Published var tvProfileBlocked = false
    @Published var busy = false
    @Published var alert: String?

    func load() async {
        let p = await Task.detached { OTAStore.isPrefsBlocked }.value
        prefsBlocked = p
        wantBlock = p
        let tv = await Task.detached { OTAStore.isTVProfileBlocked }.value
        tvProfileBlocked = tv
        wantTVProfile = tv
    }

    func apply() async {
        guard !busy else { return }
        busy = true
        let block = wantBlock
        let tv = wantTVProfile, tvWas = tvProfileBlocked
        let result: Result<(Bool, Bool?), Error> = await Task.detached(priority: .userInitiated) {
            do {
                let log: (String) -> Void = { SamaeLog.shared.append("[ota] " + $0) }
                let prefsOK = block ? try OTAStore.block(log: log)
                                    : try OTAStore.unblock(log: log)
                var tvOK: Bool? = nil
                if tv != tvWas { tvOK = try OTAStore.applyTVProfile(tv, log: log) }
                return .success((prefsOK, tvOK))
            } catch {
                return .failure(error)
            }
        }.value
        busy = false
        switch result {
        case .success(let (prefsOK, tvOK)):
            var lines: [String] = []
            if block {
                lines.append(prefsOK ? L("OTA preference plists are set.")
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
                    Text(L("Prevents iOS from offering over-the-air updates. Two layers: the two Software Update preference plists, and the Apple TV profile. Does not stop updating through iTunes/Finder or IPSW — only OTA."))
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
