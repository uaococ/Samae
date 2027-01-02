// SPDX-License-Identifier: GPL-3.0-only
//
//  StatusBarTool.swift
//

import SwiftUI

struct StatusBarTool: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @EnvironmentObject private var model: StatusBarModel
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var preferences: SpringBoardModel
    @State private var showAdvanced = false

    // Terminus status bar overlays (formerly in Terminus Extras) and the
    // live mode that keeps them updating (formerly Live Tweaks).
    @StateObject private var overlayModel = StatusBarOverlayModel()
    @ObservedObject private var live = SamaeTerminusLiveMode.shared

    @State private var statCelsius = true
    @State private var statNetwork = true
    @State private var statCPU = false
    @State private var statLabels = true
    @State private var statNetworkOnly = false

    @State private var nsBarPosition = 2
    @AppStorage("Samae.extras.nsBarTransparent") private var nsBarTransparent = false

    @AppStorage("samae.live.statBar") private var useStatBar = false
    @AppStorage("samae.live.statCelsius") private var liveStatCelsius = true
    @AppStorage("samae.live.statNetwork") private var liveStatNetwork = true
    @AppStorage("samae.live.statCPU") private var liveStatCPU = false
    @AppStorage("samae.live.statLabels") private var liveStatLabels = true
    @AppStorage("samae.live.statNetworkOnly") private var liveStatNetworkOnly = false
    @AppStorage("samae.live.nsBar") private var useNSBar = false
    @AppStorage("samae.live.nsBarPosition") private var liveNSBarPosition = 2
    @AppStorage("samae.live.nsBarTransparent") private var liveNSBarTransparent = false
    @AppStorage("samae.live.niceBar") private var useNiceBar = false

    @State private var liveBusy = false
    @State private var liveAlertMessage: String?
    @State private var confirmStartLive = false

    private var selectedLiveCount: Int {
        [useStatBar, useNSBar, useNiceBar].filter { $0 }.count
    }

    private var preferenceKeys: Set<String> { Set(StatusBarPreferenceCatalog.tweaks.map(\.key)) }
    private var preferenceDomains: Set<PlistDomain> { Set(StatusBarPreferenceCatalog.tweaks.map(\.domain)) }
    private var isBusy: Bool { model.busy || preferences.busy || overlayModel.busy || liveBusy }
    private var alertMessage: String? {
        model.alertMessage ?? preferences.alertMessage
            ?? overlayModel.alertMessage ?? liveAlertMessage
    }

    var body: some View {
        List {
            Section {
                StatusBarPreview(config: model.config)
            } header: {
                Text(L("Preview"))
            }
            .themedCard()

            StatusPresets()
            Section {
                Toggle(L("Carrier name"), isOn: $model.config.carrierOn)
                if model.config.carrierOn {
                    TextField(L("Carrier text"), text: $model.config.carrier)
                        .textInputAutocapitalization(.never)
                }
                Toggle(L("Second SIM name"), isOn: $model.config.secondaryCarrierOn)
                if model.config.secondaryCarrierOn {
                    TextField(L("Carrier text"), text: $model.config.secondaryCarrier)
                        .textInputAutocapitalization(.never)
                }
                if model.usesArchive {
                    Picker(L("Network type"), selection: $model.config.cellularType) {
                        Text("5G").tag(10)
                        Text("5GA").tag(15)
                        Text("5G+").tag(11)
                        Text("5G UW").tag(12)
                        Text("5G UC").tag(13)
                        Text("5GE").tag(7)
                        Text("4G").tag(5)
                        Text("LTE").tag(6)
                        Text("LTE-A").tag(8)
                        Text("LTE+").tag(9)
                        Text("3G").tag(4)
                        Text("EDGE").tag(3)
                        Text("GPRS").tag(2)
                        Text("1x").tag(1)
                        Text(L("Satellite")).tag(14)
                    }
                }
            } header: {
                Text(L("Carrier"))
            } footer: {
                Text(L("Override the cellular name shown in the status bar. The second SIM only appears on a dual-SIM device."))
            }
            .themedCard()

            Section(L("Clock & Battery")) {
                Toggle(L("Clock text"), isOn: $model.config.timeOn)
                if model.config.timeOn {
                    TextField(L("Clock text"), text: $model.config.time)
                }
                Toggle(L("Battery percentage"), isOn: $model.config.batteryOn)
                if model.config.batteryOn {
                    Stepper(value: $model.config.battery, in: 0...100) {
                        LabeledContent(L("Shown value"), value: "\(model.config.battery)%")
                    }
                }
            }
            .themedCard()

            Section(L("Signal Strength")) {
                Toggle(L("Cellular bars"), isOn: $model.config.gsmOn)
                if model.config.gsmOn {
                    Stepper(value: $model.config.gsmBars, in: 0...4) {
                        LabeledContent(L("Bars"), value: "\(model.config.gsmBars)")
                    }
                }
                Toggle(L("Second SIM bars"), isOn: $model.config.secondaryGsmOn)
                if model.config.secondaryGsmOn {
                    Stepper(value: $model.config.secondaryGsmBars, in: 0...4) {
                        LabeledContent(L("Bars"), value: "\(model.config.secondaryGsmBars)")
                    }
                }
                Toggle(L("Wi-Fi bars"), isOn: $model.config.wifiOn)
                if model.config.wifiOn {
                    Stepper(value: $model.config.wifiBars, in: 0...3) {
                        LabeledContent(L("Bars"), value: "\(model.config.wifiBars)")
                    }
                }
            }
            .themedCard()

            if model.usesArchive {
                Section(L("Hide Icons")) {
                    Toggle(L("Hide Airplane Mode"), isOn: $model.config.hideAirplane)
                    Toggle(L("Hide VPN"), isOn: $model.config.hideVPN)
                    Toggle(L("Hide Location"), isOn: $model.config.hideLocation)
                    Toggle(L("Hide Rotation Lock"), isOn: $model.config.hideRotationLock)
                    Toggle(L("Hide Alarm"), isOn: $model.config.hideAlarm)
                    Toggle(L("Hide Silent Bell"), isOn: $model.config.hideRingerSilence)
                    Toggle(L("Hide Focus"), isOn: $model.config.hideQuietMode)
                    Toggle(L("Hide Bluetooth"), isOn: $model.config.hideBluetooth)
                    Toggle(L("Hide Wi-Fi"), isOn: $model.config.hideWiFi)
                    Toggle(L("Hide Cellular"), isOn: $model.config.hideCellular)
                    Toggle(L("Hide Battery"), isOn: $model.config.hideBattery)
                    Toggle(L("Hide Clock"), isOn: $model.config.hideClock)
                    Toggle(L("Hide Personal Hotspot"), isOn: $model.config.hideTethering)
                }
                .themedCard()
            }

            Section(L("Appearance")) {
                preferenceRows(StatusBarPreferenceCatalog.appearance)
            }
            .themedCard()

            Section(L("UIKit Apps")) {
                preferenceRows(StatusBarPreferenceCatalog.appAppearance)
            }
            .themedCard()

            Section(L("Behavior")) {
                preferenceRows(StatusBarPreferenceCatalog.behavior)
            }
            .themedCard()

            Section {
                DisclosureGroup(L("Advanced"), isExpanded: $showAdvanced) {
                    preferenceRows(StatusBarPreferenceCatalog.advanced)
                }
                Button {
                    Task { await preferences.apply(domains: preferenceDomains, keys: preferenceKeys) }
                } label: {
                    Label(L("Apply Preferences"), systemImage: "checkmark.circle")
                }
                .disabled(!preferences.loaded || !preferences.isDirty(for: preferenceDomains, keys: preferenceKeys))
            }
            .themedCard()

            SamaeTerminusAccessNotice(isActive: app.isTerminusUser)

            if !overlayModel.status.isEmpty {
                Section {
                    ToolRow(icon: "info.circle", tint: .indigo, title: L("Status"), detail: overlayModel.status)
                }
                .themedCard()
            }

            Section {
                Toggle(L("Celsius"), isOn: $statCelsius)
                Toggle(L("Network traffic"), isOn: $statNetwork)
                Toggle(L("CPU usage"), isOn: $statCPU)
                Toggle(L("Labels"), isOn: $statLabels)
                Toggle(L("Network only"), isOn: $statNetworkOnly)
                HStack {
                    Button {
                        Task {
                            _ = await overlayModel.applyStatBar(
                                celsius: statCelsius, showNetwork: statNetwork,
                                showCPU: statCPU, showLabels: statLabels,
                                networkOnly: statNetworkOnly)
                        }
                    } label: {
                        Label(L("Apply StatBar"), systemImage: "thermometer.medium")
                    }
                    Spacer()
                    Button(role: .destructive) {
                        Task { _ = await overlayModel.stopStatBar() }
                    } label: {
                        Label(L("Stop"), systemImage: "stop.circle")
                    }
                }
                .disabled(overlayModel.busy || !app.isTerminusUser)
            } header: {
                Text(L("StatBar"))
            } footer: {
                Text(L("Shows battery temperature, free RAM, network and CPU in the status bar."))
            }
            .themedCard()

            Section {
                Picker(L("Position"), selection: $nsBarPosition) {
                    Text(L("Top Left")).tag(0)
                    Text(L("Bottom Left")).tag(1)
                    Text(L("Top Right")).tag(2)
                    Text(L("Bottom Right")).tag(3)
                    Text(L("Center")).tag(4)
                }
                Toggle(L("Transparent background"), isOn: $nsBarTransparent)
                HStack {
                    Button {
                        Task {
                            _ = await overlayModel.applyNSBar(
                                position: nsBarPosition,
                                transparent: nsBarTransparent)
                        }
                    } label: {
                        Label(L("Apply NSBar"), systemImage: "network")
                    }
                    Spacer()
                    Button(role: .destructive) {
                        Task { _ = await overlayModel.stopNSBar() }
                    } label: {
                        Label(L("Stop"), systemImage: "stop.circle")
                    }
                }
                .disabled(overlayModel.busy || !app.isTerminusUser)
            } header: {
                Text(L("NSBar"))
            } footer: {
                Text(L("Shows real-time network speed in a status bar text slot."))
            }
            .themedCard()

            Section {
                HStack {
                    Button {
                        Task { _ = await overlayModel.applyNiceBarLiteDefault() }
                    } label: {
                        Label(L("Apply Default NiceBar Lite"), systemImage: "textformat.size")
                    }
                    Spacer()
                    Button(role: .destructive) {
                        Task { _ = await overlayModel.stopNiceBarLite() }
                    } label: {
                        Label(L("Stop"), systemImage: "stop.circle")
                    }
                }
                .disabled(overlayModel.busy || !app.isTerminusUser)
            } header: {
                Text(L("NiceBar Lite"))
            } footer: {
                Text(L("Uses Samae's default layout: clock at top left, battery percent at top right, and free RAM at bottom left."))
            }
            .themedCard()

            Section {
                LabeledContent(L("Mode"), value: live.isActive ? L("Running") : L("Off"))
                if !live.status.isEmpty {
                    Text(live.status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if live.isActive {
                    Button(role: .destructive) {
                        live.stop()
                    } label: {
                        Label(L("Stop Live Tweaks"), systemImage: "stop.fill")
                    }
                    .disabled(liveBusy)
                } else {
                    Button {
                        confirmStartLive = true
                    } label: {
                        Label(L("Start Live Tweaks"), systemImage: "play.fill")
                    }
                    .disabled(liveBusy || !app.isTerminusUser || !live.isSupported || selectedLiveCount == 0)
                }
            } header: {
                Text(L("Session"))
            } footer: {
                Text(live.isSupported
                     ? L("Live Tweaks keeps a SpringBoard session open while it runs. After you stop it, you can start again or use another Terminus session without reopening Samae.")
                     : L("Live Tweaks requires the local Duo SpringBoard session and its main-run-loop pump. It is unavailable on this device or route."))
            }
            .themedCard()

            Section {
                Toggle(L("StatBar"), isOn: $useStatBar)
                if useStatBar {
                    Toggle(L("Celsius"), isOn: $liveStatCelsius)
                    Toggle(L("Network speed"), isOn: $liveStatNetwork)
                    Toggle(L("CPU usage"), isOn: $liveStatCPU)
                    Toggle(L("Labels"), isOn: $liveStatLabels)
                    Toggle(L("Network only"), isOn: $liveStatNetworkOnly)
                }
                Toggle(L("NSBar"), isOn: $useNSBar)
                if useNSBar {
                    Picker(L("NSBar position"), selection: $liveNSBarPosition) {
                        Text(L("Top left")).tag(0)
                        Text(L("Bottom left")).tag(1)
                        Text(L("Top right")).tag(2)
                        Text(L("Bottom right")).tag(3)
                        Text(L("Center")).tag(4)
                    }
                    Toggle(L("Transparent NSBar background"), isOn: $liveNSBarTransparent)
                }
                Toggle(L("NiceBar Lite (default layout)"), isOn: $useNiceBar)
                if useNiceBar {
                    Text(L("Clock top left, battery percent top right, and free RAM bottom left."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text(L("Live Tweaks"))
            } footer: {
                Text(L("Changes here take effect when you start Live Tweaks. Stop Live Tweaks before changing the selection."))
            }
            .themedCard()

            Section {
                Label(L("Samae must stay running in the background."), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(L("Live Tweaks uses a silent audio keep-alive and will use more battery. Turn it off before force-closing Samae. Force-quitting or crashing while it is on can leave SpringBoard frozen until iOS restarts it. Stop Live Tweaks or respring to remove the overlays."))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .themedCard()

            Section {
                if preferences.hasBackup(for: preferenceDomains, keys: preferenceKeys) {
                    Button(role: .destructive) {
                        Task { await preferences.restoreOriginal(domains: preferenceDomains, keys: preferenceKeys) }
                    } label: {
                        Label(L("Restore original preferences"), systemImage: "arrow.uturn.backward")
                    }
                    .disabled(!preferences.loaded)
                }
                Button(role: .destructive) {
                    Task { await model.restoreOriginal() }
                } label: {
                    Label(L("Restore original status bar"), systemImage: "arrow.uturn.backward")
                }
                .disabled(model.busy)
                Button(role: .destructive) {
                    Task { await model.resetArchive() }
                } label: {
                    Label(L("Reset status bar"), systemImage: "trash")
                }
                .disabled(model.busy)
            } footer: {
                Text(L("Reset fully deletes the status bar override file so iOS falls back to the real status bar."))
            }
            .themedCard()
        }
        .disabled(isBusy)
        .navigationTitle(L("Status Bar"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Apply")) { Task { await model.apply() } }
                    .samaeApplyCapsule()
                    .disabled(isBusy || !model.canApply)
            }
        }
        .task { await preferences.load() }
        .onAppear {
            live.syncWithNative()
        }
        .overlay {
            if model.busy {
                BusyOverlay(title: model.busyTitle, log: model.log)
            } else if preferences.busy {
                BusyOverlay(title: preferences.busyTitle, log: preferences.log)
            } else if overlayModel.busy {
                BusyOverlay(title: L("Talking to SpringBoard…"), log: [])
            } else if liveBusy {
                BusyOverlay(title: L("Starting Live Tweaks…"), log: [])
            }
        }
        .confirmationDialog(L("Start Live Tweaks?"), isPresented: $confirmStartLive, titleVisibility: .visible) {
            Button(L("Start")) {
                Task { await startLive() }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("Live Tweaks keeps a connection into SpringBoard open. Samae must keep running in the background and will use more battery. Turn it off before force-closing Samae."))
        }
        .animation(.easeInOut(duration: 0.18), value: isBusy)
        .resultBubble(message: Binding(
            get: { alertMessage },
            set: { if $0 == nil { clearAlert() } }
        ), when: !(model.offerRespring || preferences.suggestRespring))
        .alert(Brand.name, isPresented: Binding(
            get: { alertMessage != nil && (model.offerRespring || preferences.suggestRespring) },
            set: { if !$0 { clearAlert() } }
        )) {
            Button(L("Restart SpringBoard")) { clearAlert(); app.respring() }
            Button(L("Later"), role: .cancel) { clearAlert() }
        } message: {
            Text(alertMessage ?? "")
        }
    }

    private func clearAlert() {
        model.alertMessage = nil
        model.offerRespring = false
        preferences.alertMessage = nil
        preferences.suggestRespring = false
        overlayModel.alertMessage = nil
        liveAlertMessage = nil
    }

    private func startLive() async {
        guard !liveBusy else { return }
        liveBusy = true
        let access = await Task.detached(priority: .userInitiated) {
            SamaeTerminusAccess.ensureAccess()
        }.value
        guard access else {
            liveBusy = false
            liveAlertMessage = SamaeTerminusAccess.statusText.isEmpty
                ? L("Terminus is not active.")
                : SamaeTerminusAccess.statusText
            return
        }
        let outcome = await live.start(
            statBar: useStatBar, statCelsius: liveStatCelsius,
            statNetwork: liveStatNetwork, statCPU: liveStatCPU,
            statLabels: liveStatLabels, statNetworkOnly: liveStatNetworkOnly,
            nsBar: useNSBar, nsBarPosition: liveNSBarPosition,
            nsBarTransparent: liveNSBarTransparent, niceBar: useNiceBar)
        liveBusy = false
        if !outcome.0 { liveAlertMessage = outcome.1 }
    }

    private func preferenceRows(_ tweaks: [SBTweak]) -> some View {
        let available = SBCatalog.availableTweaks.map(\.key)
        return ForEach(tweaks.filter { available.contains($0.key) }) { tweak in
            Toggle(isOn: Binding(
                get: { preferences.state[tweak.key] ?? false },
                set: { preferences.state[tweak.key] = $0 }
            )) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L(tweak.titleKey))
                    Text(L(tweak.detailKey))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(!preferences.loaded)
        }
    }
}

private struct StatusBarPreview: View {
    let config: StatusBarConfig

    var body: some View {
        HStack(spacing: 8) {
            if !config.hideClock {
                Text(config.timeOn && !config.time.isEmpty ? config.time : "9:41")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if config.carrierOn || config.secondaryCarrierOn {
                VStack(alignment: .trailing, spacing: 2) {
                    if config.carrierOn && !config.carrier.isEmpty {
                        Text(config.carrier).lineLimit(1)
                    }
                    if config.secondaryCarrierOn && !config.secondaryCarrier.isEmpty {
                        Text(config.secondaryCarrier).lineLimit(1)
                    }
                }
                .layoutPriority(-1)
            }
            if !config.hideCellular {
                signalBars(config.gsmOn ? config.gsmBars : 4, label: L("Cellular bars"))
                if config.secondaryGsmOn {
                    signalBars(config.secondaryGsmBars, label: L("Second SIM bars"))
                }
            }
            if !config.hideWiFi {
                let count = config.wifiOn ? config.wifiBars : 3
                Image(systemName: count == 0 ? "wifi.slash" : "wifi", variableValue: Double(count) / 3)
                    .accessibilityLabel(Text(L("Wi-Fi bars")))
                    .accessibilityValue(Text("\(count)"))
                    .opacity(count == 0 ? 0.45 : 1)
            }
            if !config.hideBattery {
                if config.batteryOn {
                    Text(Double(config.battery) / 100, format: .percent)
                        .monospacedDigit()
                }
                Image(systemName: batterySymbol)
                    .accessibilityLabel(Text(L("Battery percentage")))
            }
        }
        .font(.subheadline)
        .padding(16)
        .frame(minHeight: 58)
        .samaePanel(22)
        .accessibilityElement(children: .combine)
    }

    private func signalBars(_ filled: Int, label: String) -> some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { index in
                Capsule()
                    .fill(Color.primary.opacity(index < filled ? 1 : 0.22))
                    .frame(width: 3, height: CGFloat(4 + index * 3))
            }
        }
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text("\(filled)"))
    }

    private var batterySymbol: String {
        guard config.batteryOn else { return "battery.100percent" }
        let level = min(100, max(0, ((config.battery + 12) / 25) * 25))
        return "battery.\(level)percent"
    }
}

/// One-shot StatBar / NSBar / NiceBar Lite overlays, moved here from
/// Terminus Extras so every status bar entry lives on this page.
@MainActor
private final class StatusBarOverlayModel: ObservableObject {
    @Published var busy = false
    @Published var alertMessage: String?
    @Published var status = ""

    private func run(_ operation: @escaping () -> (Bool, String)) async -> Bool {
        guard !busy else { return false }
        busy = true
        let outcome = await Task.detached(priority: .userInitiated) {
            operation()
        }.value
        busy = false
        if outcome.0 {
            status = outcome.1
        } else {
            alertMessage = outcome.1
        }
        return outcome.0
    }

    private func ensureTerminus() -> String? {
        guard SamaeTerminusAccess.ensureAccess() else {
            return SamaeTerminusAccess.statusText.isEmpty
                ? L("Terminus is not active.") : SamaeTerminusAccess.statusText
        }
        return nil
    }

    func applyStatBar(celsius: Bool, showNetwork: Bool, showCPU: Bool,
                      showLabels: Bool, networkOnly: Bool) async -> Bool {
        await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusApplyStatBar(celsius, showNetwork, showCPU,
                                               showLabels, networkOnly, &error)
            return ok
                ? (true, L("StatBar applied."))
                : (false, (error as String?) ?? L("SpringBoard did not accept StatBar."))
        }
    }

    func stopStatBar() async -> Bool {
        await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusStopStatBar(&error)
            return ok
                ? (true, L("StatBar stopped."))
                : (false, (error as String?) ?? L("SpringBoard did not stop StatBar."))
        }
    }

    func applyNSBar(position: Int, transparent: Bool) async -> Bool {
        await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusApplyNSBar(position, transparent, &error)
            return ok
                ? (true, L("NSBar applied."))
                : (false, (error as String?) ?? L("SpringBoard did not accept NSBar."))
        }
    }

    func stopNSBar() async -> Bool {
        await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusStopNSBar(&error)
            return ok
                ? (true, L("NSBar stopped."))
                : (false, (error as String?) ?? L("SpringBoard did not stop NSBar."))
        }
    }

    func applyNiceBarLiteDefault() async -> Bool {
        await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusApplyNiceBarLiteDefault(&error)
            return ok
                ? (true, L("NiceBar Lite applied with the default layout."))
                : (false, (error as String?) ?? L("SpringBoard did not accept NiceBar Lite."))
        }
    }

    func stopNiceBarLite() async -> Bool {
        await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusStopNiceBarLite(&error)
            return ok
                ? (true, L("NiceBar Lite stopped."))
                : (false, (error as String?) ?? L("SpringBoard did not stop NiceBar Lite."))
        }
    }
}
