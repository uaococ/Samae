// SPDX-License-Identifier: GPL-3.0-only
//
//  SettingsView.swift
//  Settings tab: access, diagnostics and app data.
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

private enum SamaeTerminusRunIntent {
    case run
    case testAccess
}

private struct AccessCheckView: View {
    let report: AccessCheckReport
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var log = SamaeLog.shared
    @State private var export: TemporaryExport?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(report.summary)
                        .font(.subheadline)
                } header: {
                    Text(L("Summary"))
                }
                .themedCard()
                Section {
                    ForEach(report.checks) { check in
                        HStack(alignment: .top, spacing: 12) {
                            Text(check.status.emoji)
                                .font(.title3)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(check.title).font(.headline)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(check.status.label)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(statusColor(check.status))
                                if !check.detail.isEmpty {
                                    Text(check.detail)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .textSelection(.enabled)
                                }
                            }
                        }
                        .padding(.vertical, 3)
                    }
                } header: {
                    Text(L("Access Checks"))
                }
                .themedCard()
                Section {
                    Text(report.signing)
                        .font(.footnote)
                        .textSelection(.enabled)
                } header: {
                    Text(L("Signing"))
                } footer: {
                    Text(L("Details are also available in Session Log. Use Share Logs to send this report with the session log."))
                }
                .themedCard()
            }
            .samaeScreen()
            .navigationTitle(L("Access Check"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { shareLogs() } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel(L("Share Logs"))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Done")) { dismiss() }
                }
            }
            .sheet(item: $export) { ShareSheet(export: $0) }
        }
    }

    private func shareLogs() {
        var text = "Samae Test Access Report\n"
        text += "Generated: \(ISO8601DateFormatter().string(from: Date()))\n"
        text += "App: \(Brand.version) (\(Brand.build))\n"
        text += "Device: \(SamaeDevice.effectiveModelIdentifier), iOS \(SamaeDevice.osVersionString) (\(SamaeDevice.buildNumber))\n\n"
        text += "=== Summary ===\n\(report.summary)\n\n"
        text += "=== Signing ===\n\(report.signing)\n\n"
        text += "=== Access Checks ===\n"
        for check in report.checks {
            text += "\(check.status.emoji) \(check.title): \(check.status.label)\n"
            if !check.detail.isEmpty {
                text += "    \(check.detail)\n"
            }
        }

        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        for (label, filename) in [("Saved Terminus status", "terminus_status.txt"),
                                  ("Unfinished-attempt state", ".terminus_attempts")] {
            guard let documents,
                  let data = try? String(contentsOf: documents.appendingPathComponent(filename),
                                         encoding: .utf8),
                  !data.isEmpty else { continue }
            text += "\n=== \(label) ===\n\(data)"
            if !data.hasSuffix("\n") { text += "\n" }
        }

        text += "\n=== Session Log ===\n"
        text += log.lines.isEmpty ? "(empty)\n" : log.text

        let filename = "Samae-TestAccess-\(Int(Date.now.timeIntervalSince1970)).log"
        export = try? TemporaryExport(data: Data(text.utf8), name: filename)
    }

    private func statusColor(_ status: AccessCheckReport.Status) -> Color {
        switch status {
        case .works: return .green
        case .limited: return .orange
        case .unavailable: return .red
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showResetOptions = false
    @AppStorage(AppDataReset.requestKey) private var pendingReset = ""
    @AppStorage(AppDataReset.failureKey) private var resetFailed = false
    @State private var pendingTerminusIntent: SamaeTerminusRunIntent?
    @State private var showCarrierPicker = false
    @State private var experimentalAvailable = false
    @State private var experimentalEnabled = false
    @Environment(\.scenePhase) private var scenePhase
    @State private var lifecycleRefresh = 0

    var body: some View {
        List {
            SamaeHomePageHeader(title: L("Settings"))
            if !model.isTerminusMode && Hotd0g.bundleMismatch() {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Label(L("Signature mismatch"), systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(L("The signed application-identifier does not match this app's bundle ID, so siriactionsd refuses the helper connection (4097). Re-sign with a profile whose App ID matches the bundle ID. The MobileGestalt token only covers the MobileGestalt cache; Library tools need the matching signature."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(Hotd0g.signingSummary())
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text(L("Signing"))
                }
                .themedCard()
            }

            Section {
                Button {
                    model.beginManualAccessSession()
                    if model.isTerminusMode {
                        if !Hotd0g.storageClassNeedsCarrier {
                            if !SamaeTerminusAccess.isActive ||
                                (SamaeTerminusAccess.requiresManualStart && !kernelSessionActive) {
                                if SamaeTerminusAccess.requiresManualStart {
                                    pendingTerminusIntent = .run
                                } else {
                                    model.startTerminus(retry: true, userInitiated: true)
                                }
                            } else {
                                Task {
                                    if await model.ensureAccessReady() {
                                        await model.rescan(showSpinner: false)
                                    }
                                }
                            }
                        } else {
                            showCarrierPicker = true
                        }
                    } else {
                        Task {
                            if await model.ensureAccessReady() {
                                await model.rescan(showSpinner: false)
                            } else if model.needsCarrier {
                                showCarrierPicker = true
                            }
                        }
                    }
                } label: {
                    ToolRow(icon: model.accessReady ? "checkmark.shield.fill" : (model.isTerminusMode ? "cpu" : "folder.badge.plus"),
                            tint: model.accessReady ? .green : .orange,
                            title: model.accessReady ? L("Access Connected") : (model.isTerminusMode ? L("Terminus Access") : L("Set Up Access")),
                            detail: model.accessReady ? model.carrierDetail : L("Tap to obtain access for this session"))
                }
                .buttonStyle(.plain)
                .sheet(isPresented: $showCarrierPicker) {
                    CarrierFolderPicker { url in
                        model.setCarrier(url)
                    }
                    .ignoresSafeArea()
                }
                if !model.isSamaeNativeMode && SamaeTerminusAccess.isSupported &&
                    (!SamaeTerminusAccess.isActive ||
                     (SamaeTerminusAccess.requiresManualStart && !kernelSessionActive)) {
                    Button {
                        pendingTerminusIntent = .run
                    } label: {
                        ToolRow(icon: "play.fill", tint: .purple,
                                title: L("Run Terminus"),
                                detail: model.isStartingTerminus
                                    ? L("Starting Terminus…")
                                    : (SamaeTerminusAccess.requiresManualStart
                                        ? L("A18/M4: start the fresh kernel/ANE chain manually. A run can restart the iPhone.")
                                        : L("Start a fresh Terminus kernel/ANE session.")))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isStartingTerminus || model.isTestingAccess)
                }
                Button {
                    if SamaeTerminusAccess.isSupported, !kernelSessionActive,
                       SamaeTerminusAccess.requiresManualStart {
                        pendingTerminusIntent = .testAccess
                    } else {
                        model.testAccess()
                    }
                } label: {
                    ToolRow(icon: "stethoscope", tint: .blue,
                            title: L("Test Access"),
                            detail: model.isTestingAccess
                                ? L("Checking which locations Samae can read…")
                                : L("See which system locations Samae can read"))
                }
                .buttonStyle(.plain)
                .disabled(model.isTestingAccess)
                if experimentalAvailable {
                    Toggle(isOn: Binding(
                        get: { experimentalEnabled },
                        set: { newValue in
                            SamaeTerminusAccess.setExperimentalEnabled(newValue)
                            experimentalEnabled = newValue
                        })) {
                        ToolRow(icon: "flask.fill", tint: .orange,
                                title: L("Experimental Terminus"),
                                detail: L("Try this device's provisional Terminus profile"))
                    }
                    .tint(.orange)
                    .disabled(model.isSamaeNativeMode)
                    if experimentalEnabled, !SamaeTerminusAccess.experimentalIdentifier.isEmpty {
                        LabeledContent(L("Profile"), value: SamaeTerminusAccess.experimentalIdentifier)
                    }
                }
                NavigationLink {
                    SandboxTokenView()
                        .toolbar(.visible, for: .navigationBar)
                } label: {
                    ToolRow(icon: "key.horizontal.fill", tint: .teal,
                            title: L("Sandbox Token"),
                            detail: L("Run under any Bundle ID with a blobswap token"))
                }
            } header: {
                Text(L("Access"))
            } footer: {
                if model.isSamaeNativeMode {
                    Text(L("Samae Native mode owns this run. Samae's Terminus engine is off; terminate Samae to return to the normal Terminus route."))
                        .font(.footnote)
                        .foregroundStyle(.orange)
                } else if SamaeTerminusAccess.isSupported && SamaeTerminusAccess.requiresManualStart &&
                    (!SamaeTerminusAccess.isActive || !kernelSessionActive) {
                    Text(L("A18/M4 requires a manual Terminus start because a fresh run can restart the iPhone. Save your work, then use Run Terminus."))
                        .font(.footnote)
                } else if !model.accessReady {
                    if model.isTerminusMode {
                        Text(L("Tap Set Up Access to start Terminus and open full file access. Use Test Access to check the route."))
                            .font(.footnote)
                    } else {
                        Text(L("Pick any folder under On My iPhone. Samae only uses its FileProvider identifier; its contents are never read."))
                            .font(.footnote)
                    }
                }
                if experimentalAvailable {
                    Text(L("Experimental Terminus uses a provisional device profile. A run can fail or restart the iPhone. Save your work before using Run Terminus."))
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            .themedCard()


            Section(L("Diagnostics")) {
                NavigationLink {
                    DiagnosticsView()
                } label: {
                    HStack(spacing: 14) { SamaeIconBadge(icon: "stethoscope", tint: .teal); Text(L("Diagnostics")).foregroundStyle(.primary) }
                }
                NavigationLink { LogView() } label: {
                    ToolRow(icon: "text.alignleft", tint: .gray, title: L("Session Log"),
                            detail: L("View diagnostics and manage logs"))
                }
            }
            .themedCard()

            Section(L("App Data")) {
                NavigationLink { BackupsView() } label: {
                    ToolRow(icon: "clock.arrow.circlepath", tint: .purple, title: L("Backups"),
                            detail: L("Snapshot and restore your settings"))
                }
                NavigationLink { SettingsTransfer() } label: {
                    ToolRow(icon: "arrow.left.arrow.right", tint: .teal, title: L("Transfer settings"),
                            detail: L("Import or export settings and presets"))
                }
                Button(role: .destructive) {
                    showResetOptions = true
                } label: {
                    ToolRow(icon: "arrow.counterclockwise", tint: .red, title: L("Reset App Data"),
                            detail: L("Clear local settings and saved content"))
                }
                .buttonStyle(.plain)

                if !pendingReset.isEmpty {
                    Label(resetStatus,
                          systemImage: resetFailed ? "exclamationmark.triangle" : "clock")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button(L("Cancel scheduled reset")) {
                        pendingReset = ""
                        resetFailed = false
                    }
                }
            }
            .themedCard()

            Text("\(L("Version")) \(Brand.version) (\(Brand.build))")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
                .padding(.bottom, 20)
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)

        }
        .samaeHomeScreen()
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                lifecycleRefresh &+= 1
                refreshTerminusExperimental()
            }
        }
        .onAppear { refreshTerminusExperimental() }
        .alert(L("Reset App Data"), isPresented: $showResetOptions) {
            Button(L("Reset Everything Including Backups"), role: .destructive) { scheduleReset(.everything) }
            Button(L("Reset App Data and Keep Backups"), role: .destructive) { scheduleReset(.keepBackups) }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("This clears Samae’s local settings, saved artwork, and imports when you reopen the app. Changes already applied to iOS remain in effect."))
        }
        .sheet(item: $model.accessTestResult) { report in
            AccessCheckView(report: report)
        }
        .alert(L("Access"), isPresented: Binding(
            get: { model.carrierError != nil },
            set: { if !$0 { model.carrierError = nil } }
        )) {
            Button(L("OK")) { model.carrierError = nil }
        } message: {
            Text(model.carrierError ?? "")
        }
        .alert(L("Run Terminus?"), isPresented: Binding(
            get: { pendingTerminusIntent != nil },
            set: { if !$0 { pendingTerminusIntent = nil } }
        )) {
            Button(L("Run Terminus"), role: .destructive) {
                let intent = pendingTerminusIntent
                pendingTerminusIntent = nil
                switch intent {
                case .run:
                    model.startTerminus(retry: true, userInitiated: true)
                case .testAccess:
                    model.testAccess()
                case .none:
                    break
                }
            }
            Button(L("Cancel"), role: .cancel) { pendingTerminusIntent = nil }
        } message: {
            Text(terminusRunMessage)
        }
    }

    private var terminusRunMessage: String {
        let prefix = pendingTerminusIntent == .testAccess
            ? L("Test Access will first try to start Terminus.")
            : L("This starts a fresh Terminus kernel/ANE session.")
        var parts = [prefix]
        if SamaeTerminusAccess.requiresManualStart {
            parts.append(L("On A18/M4 devices a fresh run can restart the iPhone. Save any important work before continuing."))
        }
        if SamaeTerminusAccess.experimentalEnabled && SamaeTerminusAccess.experimentalAvailable {
            parts.append(L("Experimental Terminus uses a provisional profile. A run can fail or restart the iPhone. Save any important work before continuing."))
        }
        return parts.joined(separator: "\n\n")
    }

    /// Reads the live C state while also depending on `lifecycleRefresh`, so
    /// SwiftUI re-evaluates the Run button after a background cleanup.
    private var kernelSessionActive: Bool {
        _ = lifecycleRefresh
        return SamaeTerminusAccess.kernelSessionActive
    }

    private func refreshTerminusExperimental() {
        experimentalAvailable = SamaeTerminusAccess.experimentalAvailable
        experimentalEnabled = SamaeTerminusAccess.experimentalEnabled
    }

    private var resetStatus: String {
        if resetFailed { return L("Some data could not be cleared. Samae will retry when reopened.") }
        return pendingReset == AppDataReset.keepBackups.rawValue
            ? L("Quit and reopen Samae to reset its local data and keep your backups.")
            : L("Quit and reopen Samae to reset its local data and delete its backups.")
    }

    private func scheduleReset(_ mode: AppDataReset) {
        pendingReset = mode.rawValue
        resetFailed = false
    }


}

private struct CarrierFolderPicker: UIViewControllerRepresentable {
    let onPick: @MainActor (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let onPick: @MainActor (URL) -> Void
        private var completed = false

        init(onPick: @escaping @MainActor (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            guard !completed, let url = urls.first else { return }
            completed = true
            onPick(url)
        }
    }
}
