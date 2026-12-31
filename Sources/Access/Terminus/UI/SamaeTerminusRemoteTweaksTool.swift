// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeTerminusRemoteTweaksTool.swift
//  Samae
//
//  Additional Terminus TaskRop SpringBoard actions that are available only
//  while Terminus access is active.

import SwiftUI

@MainActor
final class SamaeTerminusRemoteTweaksModel: ObservableObject {
    @Published var busy = false
    @Published var alertMessage: String?
    @Published var status = ""
    @Published var hudValue = -1

    private func finish(_ outcome: (Bool, String)) {
        busy = false
        if outcome.0 {
            status = outcome.1
        } else {
            alertMessage = outcome.1
        }
    }

    private func run(_ operation: @escaping () -> (Bool, String)) async {
        guard !busy else { return }
        busy = true
        let outcome = await Task.detached(priority: .userInitiated) {
            operation()
        }.value
        finish(outcome)
    }

    func applyTimeFormat(_ format: String, liveSeconds: Bool) async {
        guard !busy else { return }
        await run {
            guard SamaeTerminusAccess.ensureAccess() else {
                return (false, SamaeTerminusAccess.statusText.isEmpty
                    ? L("Terminus is not active.") : SamaeTerminusAccess.statusText)
            }
            var error: NSString?
            let ok = SamaeTerminusSetStatusBarTimeFormatLive(format, liveSeconds, &error)
            return ok
                ? (true, L("The status bar time format was applied."))
                : (false, (error as String?) ?? L("SpringBoard did not accept the format."))
        }
    }

    func applyGrid(columns: Int, rows: Int) async {
        guard !busy else { return }
        await run {
            guard SamaeTerminusAccess.ensureAccess() else {
                return (false, SamaeTerminusAccess.statusText.isEmpty
                    ? L("Terminus is not active.") : SamaeTerminusAccess.statusText)
            }
            var error: NSString?
            let ok = SamaeTerminusSetHomeScreenGrid(columns, rows, &error)
            return ok
                ? (true, L("The Home Screen grid was applied."))
                : (false, (error as String?) ?? L("SpringBoard did not accept the grid."))
        }
    }

    func enableUpsideDown() async {
        guard !busy else { return }
        await run {
            guard SamaeTerminusAccess.ensureAccess() else {
                return (false, SamaeTerminusAccess.statusText.isEmpty
                    ? L("Terminus is not active.") : SamaeTerminusAccess.statusText)
            }
            var error: NSString?
            let ok = SamaeTerminusEnableUpsideDown(&error)
            return ok
                ? (true, L("Portrait upside-down rotation was enabled."))
                : (false, (error as String?) ?? L("SpringBoard did not accept the change."))
        }
    }

    func enableDebugOverlay() async {
        guard !busy else { return }
        await run {
            guard SamaeTerminusAccess.ensureAccess() else {
                return (false, SamaeTerminusAccess.statusText.isEmpty
                    ? L("Terminus is not active.") : SamaeTerminusAccess.statusText)
            }
            var error: NSString?
            let ok = SamaeTerminusEnableDebugOverlay(&error)
            return ok
                ? (true, L("The UIKit Debug Overlay is ready. Double-tap the status bar to open it."))
                : (false, (error as String?) ?? L("SpringBoard did not accept the overlay."))
        }
    }

    func refreshHUD() async {
        guard !busy, SamaeTerminusAccess.isActive else { return }
        busy = true
        let (value, error) = await Task.detached(priority: .userInitiated) {
            () -> (Int, String?) in
            guard SamaeTerminusAccess.ensureAccess() else {
                return (-1, SamaeTerminusAccess.statusText.isEmpty
                    ? L("Terminus is not active.") : SamaeTerminusAccess.statusText)
            }
            var error: NSString?
            let value = SamaeTerminusGetPerformanceHUD(&error)
            return (Int(value), error as String?)
        }.value
        busy = false
        if let error {
            alertMessage = error
        } else {
            hudValue = value
        }
    }

    func applyHUD(_ selection: Int) async {
        guard !busy else { return }
        await run {
            guard SamaeTerminusAccess.ensureAccess() else {
                return (false, SamaeTerminusAccess.statusText.isEmpty
                    ? L("Terminus is not active.") : SamaeTerminusAccess.statusText)
            }
            var error: NSString?
            let ok = SamaeTerminusSetPerformanceHUD(selection, &error)
            return ok
                ? (true, L("The Performance HUD setting was applied."))
                : (false, (error as String?) ?? L("SpringBoard did not accept the HUD setting."))
        }
        if alertMessage == nil {
            hudValue = selection
        }
    }
}

struct SamaeTerminusRemoteTweaksTool: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @StateObject private var model = SamaeTerminusRemoteTweaksModel()

    @State private var dateFormat = "HH:mm"
    @AppStorage("samae.terminus.liveSeconds") private var liveSeconds = false
    @State private var columns = 4
    @State private var rows = 6
    @State private var hudSelection = -1

    private let hudOptions: [(String, Int)] = [
        ("Off", -1), ("Basic", 0), ("Backdrops", 1), ("Particles", 2),
        ("Full", 3), ("Power", 5), ("EDR", 7), ("Glitches", 8),
        ("GPU Time", 9), ("Memory Bandwidth", 10),
    ]

    var body: some View {
        List {

            SamaeTerminusAccessNotice(isActive: app.isTerminusUser)

            if !model.status.isEmpty {
                Section {
                    ToolRow(icon: "info.circle", tint: .indigo, title: L("Status"), detail: model.status)
                }
                .themedCard()
            }

            Section {
                TextField(L("Date format"), text: $dateFormat)
                    .font(.body.monospaced())
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Toggle(L("Live-ticking seconds"), isOn: $liveSeconds)
                    .disabled(model.busy || !app.isTerminusUser)
                if liveSeconds {
                    Text(L("Live seconds re-render the status bar every second, which uses more battery and can make SpringBoard feel laggy. Leave off unless you want the seconds to tick."))
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
                Button {
                    Task { await model.applyTimeFormat(dateFormat, liveSeconds: liveSeconds) }
                } label: {
                    Label(L("Apply Status Bar Format"), systemImage: "clock")
                }
                .disabled(model.busy || !app.isTerminusUser)
            } header: {
                Text(L("Status Bar"))
            } footer: {
                Text(L("Example: HH:mm or HH:mm:ss. Live ticking is off by default so a seconds format updates once a minute."))
            }
            .themedCard()

            Section {
                Stepper(value: $columns, in: 1...10) {
                    LabeledContent(L("Columns"), value: "\(columns)")
                }
                Stepper(value: $rows, in: 1...10) {
                    LabeledContent(L("Rows"), value: "\(rows)")
                }
                Button {
                    Task { await model.applyGrid(columns: columns, rows: rows) }
                } label: {
                    Label(L("Apply Home Screen Grid"), systemImage: "square.grid.3x3")
                }
                .disabled(model.busy || !app.isTerminusUser)
            } header: {
                Text(L("Home Screen Grid"))
            } footer: {
                Text(L("Changes SpringBoard at runtime. The grid returns after a respring."))
            }
            .themedCard()

            Section {
                Button {
                    Task { await model.enableUpsideDown() }
                } label: {
                    Label(L("Enable Upside Down"), systemImage: "arrow.up.arrow.down")
                }
                .disabled(model.busy || !app.isTerminusUser)

                Button {
                    Task { await model.enableDebugOverlay() }
                } label: {
                    Label(L("Enable UIKit Debug Overlay"), systemImage: "ladybug")
                }
                .disabled(model.busy || !app.isTerminusUser)
            } header: {
                Text(L("SpringBoard"))
            } footer: {
                Text(L("After enabling the overlay, double-tap the status bar to open it."))
            }
            .themedCard()

            Section {
                Picker(L("Performance HUD"), selection: $hudSelection) {
                    ForEach(hudOptions, id: \.1) { option in
                        Text(L(option.0)).tag(option.1)
                    }
                }
                .pickerStyle(.menu)
                Button {
                    Task { await model.applyHUD(hudSelection) }
                } label: {
                    Label(L("Apply Performance HUD"), systemImage: "speedometer")
                }
                .disabled(model.busy || !app.isTerminusUser)
                Button {
                    Task { await model.refreshHUD() }
                } label: {
                    Label(L("Read Current HUD"), systemImage: "arrow.clockwise")
                }
                .disabled(model.busy || !app.isTerminusUser)
            } header: {
                Text(L("Performance HUD"))
            } footer: {
                Text(L("Uses SpringBoard's CoreAnimation render server debug HUD."))
            }
            .themedCard()

        }
        .navigationTitle(L("Terminus Remote Tweaks"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .overlay {
            if model.busy { BusyOverlay(title: L("Talking to SpringBoard…"), log: []) }
        }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .alert(Brand.name, isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button(L("OK")) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .onAppear {
            guard app.isTerminusUser else { return }
            Task {
                await model.refreshHUD()
                hudSelection = model.hudValue
            }
        }
    }
}
