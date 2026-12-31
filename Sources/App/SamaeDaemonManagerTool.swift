// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeDaemonManagerTool.swift
//  Samae
//
//  A modern launchd daemon manager backed by the vetted daemon catalog.

import SwiftUI

struct SamaeDaemonManagerTool: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @AppStorage("SamaeDaemonShowAdvanced") private var showAdvanced = false
    @AppStorage("SamaeDaemonRiskAcknowledged") private var riskAcknowledged = false
    @StateObject private var model = SamaeDaemonStore()
    @State private var query = ""
    @State private var showSaveConfirm = false
    @State private var showRiskSheet = false
    @State private var pendingCaution: SamaeDaemonGroupInfo?

    private var searchText: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var accessReady: Bool { app.isTerminusUser && model.kernelReady }

    private var normalizedGroups: [SamaeDaemonGroupInfo] {
        model.groups.filter { group in
            if group.legacy { return !searchText.isEmpty }
            if group.advanced && !showAdvanced { return false }
            guard !searchText.isEmpty else { return true }
            let haystack = ([group.title, group.summary, group.caution] + group.labels)
                .joined(separator: " ").lowercased()
            return haystack.contains(searchText.lowercased())
        }
    }

    private var everydayGroups: [SamaeDaemonGroupInfo] {
        normalizedGroups.filter { !$0.advanced && !$0.legacy }
    }

    private var advancedGroups: [SamaeDaemonGroupInfo] {
        normalizedGroups.filter { $0.advanced && !$0.legacy }
    }

    private var legacyGroups: [SamaeDaemonGroupInfo] {
        model.groups.filter { $0.legacy }
    }

    private var hasAdvancedGroups: Bool {
        model.groups.contains { $0.advanced }
    }

    private var listContent: some View {
        List {

            if !accessReady {
                Section {
                    ToolRow(icon: "exclamationmark.triangle.fill", tint: .orange,
                            title: L("Terminus Access Required"),
                            detail: accessDetail)
                }
                .themedCard()
            }

            if model.restartPending {
                Section {
                    Label(L("Restart required"), systemImage: "restart.circle.fill")
                        .foregroundStyle(.orange)
                    Text(L("Saved daemon changes take effect after the next restart. Running services are not stopped immediately."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .themedCard()
            }

            Section {
                Label(L("Changing the wrong daemon can break core features"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(L("Samae only edits launchd's disabled.plist and never stops a running service. A restart is required. The original list is backed up in Samae's Documents folder before the first save."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if !riskAcknowledged {
                    Button {
                        showRiskSheet = true
                    } label: {
                        Label(L("Review the safety warning"), systemImage: "exclamationmark.shield")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SamaeActionStyle(prominent: true))
                }
                if model.directoryRestorePending {
                    Label(L("launchd's folder permissions still need to be restored before the next save. Open Settings → Access → Run Terminus, then return here."),
                          systemImage: "exclamationmark.shield")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if let error = model.alertMessage {
                    Text(error).font(.footnote).foregroundStyle(.red)
                } else if !model.status.isEmpty {
                    Text(model.status).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .themedCard()

            if !everydayGroups.isEmpty {
                Section {
                    ForEach(everydayGroups) { group in
                        daemonRow(group)
                    }
                } header: {
                    Text(L("Everyday Groups"))
                }
                .themedCard()
            }

            Section {
                Toggle(L("Show advanced groups"), isOn: $showAdvanced)
                if !advancedGroups.isEmpty {
                    ForEach(advancedGroups) { group in
                        daemonRow(group)
                    }
                }
                if !hasAdvancedGroups {
                    Text(L("No advanced groups are available in this build."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(L("Advanced"))
            } footer: {
                Text(L("Advanced groups are hidden by default because they disable services other parts of iOS rely on."))
            }
            .themedCard()

            if !legacyGroups.isEmpty {
                Section {
                    ForEach(legacyGroups) { group in
                        daemonRow(group)
                    }
                } header: {
                    Text(L("Legacy Recovery"))
                } footer: {
                    Text(L("These entries were disabled by older builds. They can only be switched back on."))
                }
                .themedCard()
            }
        }
    }

    var body: some View {
        listContent
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text(L("Search daemons or labels")))
        .navigationTitle(L("Daemon Manager"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .safeAreaInset(edge: .bottom) {
            if model.hasChanges {
                stagedBar
            }
        }
        .overlay {
            if model.loading || model.saving {
                BusyOverlay(title: model.saving ? L("Saving daemon list…") : L("Reading daemon list…"), log: [])
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.loading || model.saving)
        .alert(Brand.name, isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.clearAlert() } }
        )) {
            Button(L("OK")) { model.clearAlert() }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .alert(L("Disable this group?"), isPresented: Binding(
            get: { pendingCaution != nil },
            set: { if !$0 { pendingCaution = nil } }
        )) {
            Button(L("Disable"), role: .destructive) {
                if let group = pendingCaution {
                    model.setGroup(group, disabled: true)
                }
                pendingCaution = nil
            }
            Button(L("Cancel"), role: .cancel) { pendingCaution = nil }
        } message: {
            Text(pendingCaution?.caution ?? "")
        }
        .confirmationDialog(L("Save daemon changes?"), isPresented: $showSaveConfirm, titleVisibility: .visible) {
            Button(L("Save Changes"), role: .destructive) {
                Task { await model.save() }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(model.saveSummary)
        }
        .sheet(isPresented: $showRiskSheet) {
            SamaeDaemonRiskSheet(onAccept: {
                riskAcknowledged = true
                showRiskSheet = false
            }, onDecline: {
                showRiskSheet = false
            })
        }
        .task {
            await model.load()
            if !riskAcknowledged { showRiskSheet = true }
        }
        .onChange(of: scenePhase) { _, phase in
            handleScenePhase(phase)
        }
        .refreshable {
            await model.load()
            await model.refreshKernelState()
        }
    }

    private var stagedBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: L("%d change(s) staged"), model.changeCount))
                    .font(.headline)
                Text(model.kernelReady ? L("Restart required after saving")
                     : L("Terminus kernel session required to save"))
                    .font(.caption)
                    .foregroundStyle(model.kernelReady ? Color.secondary : Color.orange)
            }
            Spacer()
            Button(L("Discard")) { model.discard() }
                .buttonStyle(.bordered)
                .disabled(model.saving)
            Button(L("Save")) { showSaveConfirm = true }
                .buttonStyle(.borderedProminent)
                .disabled(model.saving || !model.kernelReady || !riskAcknowledged)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial)
        .overlay(alignment: .top) { Divider() }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        guard phase == .active else { return }
        Task { await model.refreshKernelState() }
    }

    private var accessDetail: String {
        if !app.isTerminusUser {
            return L("This tool is available only while Terminus access is active.")
        }
        return L("Saving needs a live Terminus kernel session. Open Settings → Access → Run Terminus, then return here.")
    }

    private func daemonRow(_ group: SamaeDaemonGroupInfo) -> some View {
        NavigationLink {
            SamaeDaemonGroupDetail(model: model, group: group)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: group.symbol.isEmpty ? "gearshape.2" : group.symbol)
                    .font(.title3)
                    .foregroundStyle(group.advanced ? .orange : .indigo)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(group.title).font(.body.weight(.medium))
                    Text(group.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if model.groupPartiallyDisabled(group) {
                        Text(L("Partially disabled")).font(.caption).foregroundStyle(.orange)
                    }
                    let force = model.groupForceEnabledCount(group)
                    if force > 0 {
                        Text(String(format: L("%d service(s) are force-enabled by iOS and can't be disabled here."), force))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    let missing = model.groupMissingCount(group)
                    if missing > 0 {
                        Text(String(format: L("%d service(s) are not present on this iOS version."), missing))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(groupStatus(group))
                        .font(.caption)
                        .foregroundStyle(groupStatusColor(group))
                }
                Spacer(minLength: 6)
            }
            .padding(.vertical, 3)
        }
        .contextMenu {
            Button {
                requestToggle(group, disabled: true)
            } label: {
                Label(L("Disable Group"), systemImage: "minus.circle")
            }
            .disabled(model.groupState(group) || !group.labels.contains { model.canChange($0, disable: true) })
            Button {
                model.setGroup(group, disabled: false)
            } label: {
                Label(L("Enable Group"), systemImage: "plus.circle")
            }
            .disabled(!group.labels.contains { model.isEffectivelyDisabled($0) })
        }
    }

    private func groupStatus(_ group: SamaeDaemonGroupInfo) -> String {
        let show = group.labels.filter { model.canChange($0, disable: true) || model.isEffectivelyDisabled($0) }
        let count = show.filter { model.isEffectivelyDisabled($0) }.count
        if show.isEmpty { return L("No changeable services") }
        if count == 0 { return L("All enabled") }
        if count == show.count { return L("All disabled") }
        return String(format: L("%d of %d disabled"), count, show.count)
    }

    private func groupStatusColor(_ group: SamaeDaemonGroupInfo) -> Color {
        model.groupState(group) ? .orange : .secondary
    }

    private func requestToggle(_ group: SamaeDaemonGroupInfo, disabled: Bool) {
        if disabled && !group.caution.isEmpty {
            pendingCaution = group
        } else {
            model.setGroup(group, disabled: disabled)
        }
    }
}

private struct SamaeDaemonGroupDetail: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var model: SamaeDaemonStore
    let group: SamaeDaemonGroupInfo
    @State private var pendingGroupDisable = false
    @State private var pendingLabelDisable: String?

    private var accessReady: Bool { app.isTerminusUser && model.kernelReady }

    var body: some View {
        List {
            Section {
                Text(group.summary)
                    .font(.callout)
                if !group.caution.isEmpty {
                    Label(group.caution, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                if !accessReady {
                    Label(L("Saving needs a live Terminus kernel session."), systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }

            Section {
                Toggle(L("Disable every service in this group"), isOn: Binding(
                    get: { model.groupState(group) },
                    set: { newValue in
                        if newValue {
                            if group.caution.isEmpty { model.setGroup(group, disabled: true) }
                            else { pendingGroupDisable = true }
                        } else {
                            model.setGroup(group, disabled: false)
                        }
                    }
                ))
                .disabled(model.loading || model.saving)
            } footer: {
                Text(L("Only labels in Samae's vetted catalog are written. Services that iOS force-enables or that aren't present on this version are left alone."))
            }

            Section {
                ForEach(group.labels, id: \.self) { label in
                    serviceRow(label)
                }
            } header: {
                Text(L("Services"))
            } footer: {
                Text(L("Disabled entries take effect after a restart. Enabling removes the label from launchd's disabled list."))
            }
        }
        .navigationTitle(group.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if model.hasChanges {
                HStack {
                    Text(String(format: L("%d change(s) staged"), model.changeCount))
                        .font(.footnote)
                    Spacer()
                    Button(L("Discard")) { model.discard() }
                        .buttonStyle(.bordered)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial)
                .overlay(alignment: .top) { Divider() }
            }
        }
        .alert(L("Disable this group?"), isPresented: $pendingGroupDisable) {
            Button(L("Disable"), role: .destructive) {
                model.setGroup(group, disabled: true)
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(group.caution)
        }
        .alert(L("Disable this service?"), isPresented: Binding(
            get: { pendingLabelDisable != nil },
            set: { if !$0 { pendingLabelDisable = nil } }
        )) {
            Button(L("Disable"), role: .destructive) {
                if let label = pendingLabelDisable {
                    model.setLabel(label, disabled: true)
                }
                pendingLabelDisable = nil
            }
            Button(L("Cancel"), role: .cancel) { pendingLabelDisable = nil }
        } message: {
            Text(group.caution)
        }
    }

    @ViewBuilder
    private func serviceRow(_ label: String) -> some View {
        let disabled = model.isEffectivelyDisabled(label)
        let target = !disabled
        let allowed = model.canChange(label, disable: target)
        let present = model.isPresent(label)
        let forceEnabled = model.isForceEnabled(label)
        Toggle(isOn: Binding(
            get: { disabled },
            set: { newValue in
                if newValue && !group.caution.isEmpty {
                    pendingLabelDisable = label
                } else {
                    model.setLabel(label, disabled: newValue)
                }
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.callout.monospaced())
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                if forceEnabled {
                    Text(L("Force-enabled by iOS"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if !present {
                    Text(L("Not present on this iOS version"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .disabled(model.loading || model.saving || !allowed)
    }
}

private struct SamaeDaemonRiskSheet: View {
    let onAccept: () -> Void
    let onDecline: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label(L("This tool edits system startup"), systemImage: "exclamationmark.triangle.fill")
                        .font(.headline)
                        .foregroundStyle(.orange)
                    Text(L("Daemon Manager writes to launchd's disabled.plist. Disabling the wrong service can break updates, networking, backups, Siri, Wallet, location services, logging or thermal protection. If the device becomes unstable you may need to restore the list from Samae's Documents folder."))
                        .font(.callout)
                }
                Section {
                    Label(L("Changes apply after a restart"), systemImage: "restart.circle")
                    Label(L("Samae never kills or restarts launchd"), systemImage: "nosign")
                    Label(L("Only vetted catalog labels can be changed"), systemImage: "checkmark.shield")
                }
            }
            .navigationTitle(L("Before You Continue"))
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    Button {
                        onAccept()
                    } label: {
                        Label(L("I Understand"), systemImage: "checkmark.shield.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SamaeActionStyle(prominent: true))
                    Button(L("Not Now")) { onDecline() }
                        .buttonStyle(.bordered)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial)
            }
        }
        .interactiveDismissDisabled()
    }
}
