// SPDX-License-Identifier: GPL-3.0-only
//
//  OTATool.swift
//  Block or restore iOS OTA (over-the-air) software updates.
//
//  Three layers, staged with toggles and saved together on Apply:
//    1) Preference plists (OTAStore): SUQueryCustomerBuilds=NO in the two
//       Software Update preference plists.
//    2) Update daemons (SamaeDaemonStore): the four update services are
//       written to launchd's disabled.plist, the same list and catalog the
//       Daemon Manager edits, so both screens always agree. Restart to apply.
//    3) Apple TV profile (OTAStore): MobileAsset points at a tvOS seed.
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

    func apply(daemon: SamaeDaemonStore) async {
        guard !busy else { return }
        // Validate the daemon layer before writing anything, so a daemon
        // failure (no kernel session, unreadable list) never leaves the
        // other two layers half-applied.
        if let problem = daemon.validateStaged() {
            alert = problem
            return
        }
        busy = true
        let block = wantBlock
        let tv = wantTVProfile, tvWas = tvProfileBlocked
        let daemonStaged = daemon.staged
        if !daemonStaged.isEmpty {
            let saved = await daemon.save()
            if !saved {
                busy = false
                alert = daemon.alertMessage ?? L("The daemon list couldn't be written.")
                daemon.clearAlert()
                return
            }
        }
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
            if daemonStaged.values.contains(true) {
                lines.append(L("Update daemons disabled. Restart to apply."))
            } else if daemonStaged.values.contains(false) {
                lines.append(L("Update daemons enabled. Restart to apply."))
            }
            if let tvOK {
                lines.append(tv ? (tvOK ? L("Apple TV profile applied.") : L("The Apple TV profile didn't stick."))
                                 : L("Apple TV profile removed."))
            }
            if daemonStaged.isEmpty {
                lines.append(L("Respring to apply."))
            }
            alert = lines.joined(separator: " ")
        case .failure(let e):
            alert = L("Couldn't apply: ") + "\(e.localizedDescription)"
        }
        await load()
        await daemon.load()
    }
}

struct OTATool: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @StateObject private var model = OTAModel()
    @StateObject private var daemon = SamaeDaemonStore()

    private var daemonLabels: [String] { daemon.otaGroup?.labels ?? [] }
    private var daemonDisabledCount: Int {
        daemonLabels.filter { daemon.isDisabled($0) }.count
    }
    private var daemonAllEffectivelyDisabled: Bool {
        !daemonLabels.isEmpty && daemonLabels.allSatisfy { daemon.isEffectivelyDisabled($0) }
    }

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
                    Text(L("Prevents iOS from offering over-the-air updates. Three layers: the two Software Update preference plists, disabling the four update daemons in launchd's disabled list (restart to apply), and the Apple TV profile. Does not stop updating through iTunes/Finder or IPSW — only OTA."))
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

            daemonSection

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
                    Text(L("Update daemons"))
                    Spacer()
                    if daemon.isLoaded {
                        Text(String(format: L("%d of %d disabled"), daemonDisabledCount, daemonLabels.count))
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: daemon.isLoaded && daemonDisabledCount == daemonLabels.count && !daemonLabels.isEmpty
                          ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(daemon.isLoaded && daemonDisabledCount == daemonLabels.count && !daemonLabels.isEmpty
                                         ? .green : .secondary)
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
                Button(L("Apply")) { Task { await model.apply(daemon: daemon) } }
                    .buttonStyle(.plain)
                    .fontWeight(.semibold)
                    .disabled(model.busy)
            }
        }
        .overlay { if model.busy { BusyOverlay(title: L("Applying…"), log: []) } }
        .task { await model.load() }
        .onAppear {
            Task {
                await daemon.refreshKernelState()
                if !daemon.hasChanges { await daemon.load() }
            }
        }
        .alert(L("OTA Update"), isPresented: Binding(
            get: { model.alert != nil }, set: { if !$0 { model.alert = nil } }
        )) {
            Button(L("OK")) { model.alert = nil }
        } message: {
            Text(model.alert ?? "")
        }
    }

    /// The update-daemon layer: detection reads launchd's disabled.plist
    /// through SamaeDaemonStore (shared with the Daemon Manager), the toggle
    /// only stages changes, and Apply saves them with the other layers.
    private var daemonSection: some View {
        Section {
            Toggle(L("Disable update daemons"), isOn: Binding(
                get: { daemonAllEffectivelyDisabled },
                set: { newValue in
                    // A force-enabled daemon can't be disabled; never stage a
                    // partial disable that launchd would partly ignore.
                    if newValue && !daemon.otaDisableSupported { return }
                    if let group = daemon.otaGroup {
                        daemon.setGroup(group, disabled: newValue)
                    }
                }
            ))
            .disabled(model.busy || daemon.loading || daemon.saving || !daemon.isLoaded)

            if daemon.loading && !daemon.isLoaded {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(L("Reading launchd's list…"))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else if !daemon.isLoaded {
                Label(daemon.alertMessage ?? L("The daemon list couldn't be read."),
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(.red)
            } else {
                ForEach(daemonLabels, id: \.self) { label in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(label)
                                .font(.caption.monospaced())
                                .lineLimit(2)
                                .minimumScaleFactor(0.85)
                            if daemon.isForceEnabled(label) {
                                Text(L("Force-enabled by iOS"))
                                    .font(.caption2).foregroundStyle(.orange)
                            } else if !daemon.isPresent(label) {
                                Text(L("Not present on this iOS version"))
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 6)
                        Text(L(daemon.isDisabled(label) ? "Disabled" : "Not disabled"))
                            .font(.caption)
                            .foregroundStyle(daemon.isDisabled(label) ? .orange : .secondary)
                    }
                }
                Text(String(format: L("%d of %d disabled"), daemonDisabledCount, daemonLabels.count))
                    .font(.footnote).foregroundStyle(.secondary)
            }

            if daemon.isLoaded && !daemon.otaDisableSupported {
                Label(L("One or more update daemons are force-enabled by iOS and can't be disabled on this version."),
                      systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.orange)
            }
            if !daemon.kernelReady {
                Label(L("Saving needs an active Terminus kernel session. Open Settings → Access → Test Access, then return here."),
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.orange)
            }
            if daemon.directoryRestorePending {
                Label(L("launchd's folder permissions still need to be restored before the next save. Open Settings → Access → Test Access, then return here."),
                      systemImage: "exclamationmark.shield")
                    .font(.footnote).foregroundStyle(.orange)
            }
            if daemon.restartPending {
                Label(L("Restart required"), systemImage: "restart.circle.fill")
                    .font(.footnote).foregroundStyle(.orange)
                Text(L("Saved daemon changes take effect after the next restart. Running services are not stopped immediately."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if daemon.hasChanges {
                Text(String(format: L("%d change(s) staged"), daemon.changeCount))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text(L("Update daemons"))
        } footer: {
            Text(L("Disables softwareupdated, OTATaskingAgent, softwareupdateservicesd and NRDUpdated in launchd's disabled.plist so the update services don't start. Restart to apply; turning it off removes them from the list and needs another restart."))
                .font(.footnote)
        }
        .themedCard()
    }
}
