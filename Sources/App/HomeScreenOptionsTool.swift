// SPDX-License-Identifier: GPL-3.0-only
//
//  HomeScreenOptionsTool.swift
//  Samae
//
//  The single Home Screen options page: the "Home Screen" preference group
//  (the same catalog and SpringBoardModel apply/restore flow SpringBoardTool
//  uses for that group), the Home Screen one-shot switches, the Home Screen
//  grid, Icon Layout Backup and Home Layout Extras. One-shot selections are
//  stored in the shared SamaeOneShotSelection keys, so Apply here sends the
//  full selection and does not undo the switches kept on the One-Shot page.
//

import SwiftUI

extension SamaeTerminusOneShotModel {
    func applyGrid(columns: Int, rows: Int) async {
        _ = await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusSetHomeScreenGrid(columns, rows, &error)
            return ok
                ? (true, L("The Home Screen grid was applied."))
                : (false, (error as String?) ?? L("SpringBoard did not accept the grid."))
        }
    }

    func saveIconLayoutBackup() async -> Bool {
        await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusIconLayoutBackupSaveAndWatch(&error)
            return ok
                ? (true, L("Icon layout saved. It will save again when an app opens or the device locks."))
                : (false, (error as String?) ?? "SpringBoard did not save the icon layout.")
        }
    }

    func restoreIconLayoutBackup() async -> Bool {
        await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusIconLayoutBackupRestore(&error)
            return ok
                ? (true, L("Saved icon layout restored."))
                : (false, (error as String?) ?? "SpringBoard did not restore the icon layout.")
        }
    }

    func restorePreviousIconLayoutBackup() async -> Bool {
        await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusIconLayoutBackupRestorePrevious(&error)
            return ok
                ? (true, L("Icon layout from before the last restore is back."))
                : (false, (error as String?) ?? "SpringBoard did not restore the previous layout.")
        }
    }

    func stopIconLayoutBackup() async -> Bool {
        await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusIconLayoutBackupStop(&error)
            return ok
                ? (true, L("Icon layout saving stopped. The saved files stay."))
                : (false, (error as String?) ?? "SpringBoard did not stop saving the icon layout.")
        }
    }

    func applyLayout(
        homeExtraLeft: Int, homeExtraRight: Int, homeExtraTop: Int,
        homeExtraBottom: Int, dockExtraLeft: Int, dockExtraRight: Int,
        homeScalePercent: Int, dockScalePercent: Int
    ) async -> Bool {
        // The layout code reads UIScreen and UIDevice; upstream requires this on
        // the main thread before the SpringBoard-side resize starts.
        SamaeTerminusPrepareLayoutExtras()
        return await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusApplyLayoutExtras(
                Double(homeExtraLeft), Double(homeExtraRight),
                Double(homeExtraTop), Double(homeExtraBottom),
                Double(dockExtraLeft), Double(dockExtraRight),
                Double(homeScalePercent) / 100.0,
                Double(dockScalePercent) / 100.0, &error)
            return ok
                ? (true, L("Home layout extras applied."))
                : (false, (error as String?) ?? L("SpringBoard did not accept the layout."))
        }
    }

    func restoreLayout() async -> Bool {
        await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusRestoreLayoutExtras(&error)
            return ok
                ? (true, L("Home layout restored."))
                : (false, (error as String?) ?? L("SpringBoard did not restore the layout."))
        }
    }
}

struct HomeScreenOptionsTool: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var sb: SpringBoardModel
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @StateObject private var model = SamaeTerminusOneShotModel()

    @AppStorage(SamaeOneShotSelection.Key.disableAppLibrary) private var disableAppLibrary = false
    @AppStorage(SamaeOneShotSelection.Key.disableIconFlyIn) private var disableIconFlyIn = false
    @AppStorage(SamaeOneShotSelection.Key.hideNewAppDots) private var hideNewAppDots = false
    @AppStorage(SamaeOneShotSelection.Key.hideDockBackground) private var hideDockBackground = false
    @AppStorage(SamaeOneShotSelection.Key.hidePageDots) private var hidePageDots = false
    @AppStorage(SamaeOneShotSelection.Key.hidePageDotsEmpty) private var hidePageDotsEmpty = false
    @AppStorage(SamaeOneShotSelection.Key.disableTodayView) private var disableTodayView = false
    @AppStorage(SamaeOneShotSelection.Key.circleIconsEnabled) private var circleIconsEnabled = false
    @AppStorage(SamaeOneShotSelection.Key.circleIconsRoundness) private var circleIconsRoundness = 100

    @State private var columns = 4
    @State private var rows = 6

    @AppStorage("Samae.oneShot.homeExtraLeft") private var homeExtraLeft = 0
    @AppStorage("Samae.oneShot.homeExtraRight") private var homeExtraRight = 0
    @AppStorage("Samae.oneShot.homeExtraTop") private var homeExtraTop = 0
    @AppStorage("Samae.oneShot.homeExtraBottom") private var homeExtraBottom = 0
    @AppStorage("Samae.oneShot.dockExtraLeft") private var dockExtraLeft = 0
    @AppStorage("Samae.oneShot.dockExtraRight") private var dockExtraRight = 0
    @AppStorage("Samae.oneShot.homeScalePercent") private var homeScalePercent = 100
    @AppStorage("Samae.oneShot.dockScalePercent") private var dockScalePercent = 100
    @State private var confirmIconLayoutRestore = false
    @State private var query = ""

    private let homeDomains: Set<PlistDomain> = [.globalPreferences]

    private var homeTweaks: [SBTweak] {
        SBCatalog.tweaks(in: "Home Screen", domains: homeDomains)
    }

    private var homeKeys: Set<String> { Set(homeTweaks.map(\.key)) }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var shownHomeTweaks: [SBTweak] {
        let tweaks = homeTweaks
        guard !term.isEmpty, !L("Home Screen").localizedCaseInsensitiveContains(term) else {
            return tweaks
        }
        return tweaks.filter {
            L($0.titleKey).localizedCaseInsensitiveContains(term)
                || L($0.detailKey).localizedCaseInsensitiveContains(term)
                || $0.key.localizedCaseInsensitiveContains(term)
        }
    }

    var body: some View {
        List {

            SamaeTerminusAccessNotice(isActive: app.isTerminusUser)

            if !model.status.isEmpty {
                Section {
                    ToolRow(icon: "info.circle", tint: .orange,
                            title: L("Status"), detail: model.status)
                }
                .themedCard()
            }

            if term.isEmpty {
                Section {
                    Text(L("Not every key here is guaranteed to work \u{2014} many are included in case they take effect on your device or iOS version. Glass keys in particular mostly have no effect yet."))
                        .font(.caption).foregroundStyle(.secondary)
                }
                .themedCard()
            }

            let shown = shownHomeTweaks
            if shown.isEmpty {
                ContentUnavailableView.search(text: term)
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    Label(L("Home Screen"), systemImage: "apps.iphone")
                        .font(.headline)
                    ForEach(shown) { tweak in
                        tweakRow(tweak)
                    }
                }
                .themedCard()
            }

            if sb.hasBackup(for: homeDomains, keys: homeKeys) {
                Section {
                    Button(role: .destructive) {
                        Task { await sb.restoreOriginal(domains: homeDomains, keys: homeKeys) }
                    } label: {
                        Label(L("Restore original preferences"), systemImage: "arrow.uturn.backward")
                    }
                    .disabled(sb.busy)
                }
                .themedCard()
            }

            Section {
                Toggle(L("Disable App Library"), isOn: $disableAppLibrary)
                Toggle(L("Disable Icon Fly-In"), isOn: $disableIconFlyIn)
                Toggle(L("Hide New App Dots"), isOn: $hideNewAppDots)
                Toggle(L("Hide Dock Background"), isOn: $hideDockBackground)
                Toggle(L("Hide Page Dots"), isOn: $hidePageDots)
                if hidePageDots {
                    Toggle(L("Keep the empty page slider"), isOn: $hidePageDotsEmpty)
                }
                Toggle(L("Disable Today View"), isOn: $disableTodayView)
                Toggle(L("Circle Icons"), isOn: $circleIconsEnabled)
                if circleIconsEnabled {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(L("Roundness"))
                            Spacer()
                            Text("\(circleIconsRoundness)%")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: Binding(
                            get: { Double(circleIconsRoundness) },
                            set: { circleIconsRoundness = Int($0) }
                        ), in: 60...100, step: 5)
                    }
                    Text(L("100% is a full circle; 60% is only slightly rounder than the usual icon shape."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button {
                    Task { _ = await model.applyOneShot() }
                } label: {
                    Label(L("Apply Selected Tweaks"), systemImage: "wand.and.stars")
                }
                .disabled(model.busy || !app.isTerminusUser)
            } header: {
                Text(L("SpringBoard One-Shots"))
            } footer: {
                Text(SamaeTerminusSessionReuseSupported()
                     ? L("Applied to SpringBoard for this session; a respring resets them. You can apply again or restore without reopening Samae.")
                     : L("Applied to SpringBoard for this session; a respring resets them. This A13 build allows one SpringBoard session per Samae launch, so reopen Samae before another Apply or Restore."))
            }
            .themedCard()

            Section {
                Button(role: .destructive) {
                    Task { _ = await model.undoOneShot() }
                } label: {
                    Label(L("Restore One-Shot Tweaks"), systemImage: "arrow.uturn.backward")
                }
                .disabled(model.busy || !app.isTerminusUser)
            } footer: {
                Text(L("Puts back every one-shot tweak that is still held in SpringBoard."))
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
                    Task { _ = await model.saveIconLayoutBackup() }
                } label: {
                    Label(L("Save Layout and Keep Saving"), systemImage: "square.and.arrow.down.on.square")
                }
                .disabled(model.busy || !app.isTerminusUser)
                Button {
                    confirmIconLayoutRestore = true
                } label: {
                    Label(L("Restore Saved Layout"), systemImage: "arrow.uturn.backward.circle")
                }
                .disabled(model.busy || !app.isTerminusUser)
                Button {
                    Task { _ = await model.restorePreviousIconLayoutBackup() }
                } label: {
                    Label(L("Restore Layout From Before the Last Restore"), systemImage: "clock.arrow.circlepath")
                }
                .disabled(model.busy || !app.isTerminusUser)
                Button(role: .destructive) {
                    Task { _ = await model.stopIconLayoutBackup() }
                } label: {
                    Label(L("Stop Saving Layout"), systemImage: "stop.circle")
                }
                .disabled(model.busy || !app.isTerminusUser)
            } header: {
                Text(L("Icon Layout Backup"))
            } footer: {
                Text(L("SpringBoard saves the Home Screen layout to Samae's file when an app opens or the device locks, even if Samae is closed. After a respring or restart, restore the saved layout before applying anything else. The current layout is saved before a restore so it can be brought back. Saving stops after a respring or restart."))
            }
            .themedCard()

            Section {
                Stepper(value: $homeExtraLeft, in: -40...300) {
                    LabeledContent(L("Home extra left"), value: "\(homeExtraLeft) pt")
                }
                Stepper(value: $homeExtraRight, in: -40...300) {
                    LabeledContent(L("Home extra right"), value: "\(homeExtraRight) pt")
                }
                Stepper(value: $homeExtraTop, in: -40...400) {
                    LabeledContent(L("Home extra top"), value: "\(homeExtraTop) pt")
                }
                Stepper(value: $homeExtraBottom, in: -40...400) {
                    LabeledContent(L("Home extra bottom"), value: "\(homeExtraBottom) pt")
                }
                Stepper(value: $dockExtraLeft, in: 0...200) {
                    LabeledContent(L("Dock extra left"), value: "\(dockExtraLeft) pt")
                }
                Stepper(value: $dockExtraRight, in: 0...200) {
                    LabeledContent(L("Dock extra right"), value: "\(dockExtraRight) pt")
                }
                Stepper(value: $homeScalePercent, in: 25...250) {
                    LabeledContent(L("Home icon scale"), value: "\(homeScalePercent)%")
                }
                Stepper(value: $dockScalePercent, in: 25...250) {
                    LabeledContent(L("Dock icon scale"), value: "\(dockScalePercent)%")
                }
                HStack {
                    Button {
                        Task {
                            _ = await model.applyLayout(
                                homeExtraLeft: homeExtraLeft, homeExtraRight: homeExtraRight,
                                homeExtraTop: homeExtraTop, homeExtraBottom: homeExtraBottom,
                                dockExtraLeft: dockExtraLeft, dockExtraRight: dockExtraRight,
                                homeScalePercent: homeScalePercent,
                                dockScalePercent: dockScalePercent)
                        }
                    } label: {
                        Label(L("Apply Layout"), systemImage: "square.dashed.inset.filled")
                    }
                    Spacer()
                    Button(role: .destructive) {
                        Task { _ = await model.restoreLayout() }
                    } label: {
                        Label(L("Restore"), systemImage: "arrow.uturn.backward")
                    }
                }
                .disabled(model.busy || !app.isTerminusUser)
            } header: {
                Text(L("Home Layout Extras"))
            } footer: {
                Text(L("Adds padding around the Home Screen and Dock and scales icons. Negative Home extra values move icons toward the edge; they stop before leaving the screen. A respring restores the stock layout. If Circle Icons is on, apply it again after changing the layout."))
            }
            .themedCard()
        }
        .samaeSearch(text: $query, prompt: L("Search options"))
        .navigationTitle(L("Home Screen Options"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(L("Apply")) { Task { await sb.apply(domains: homeDomains, keys: homeKeys) } }
                    .buttonStyle(.plain)
                    .fontWeight(.semibold)
                    .disabled(sb.busy || !sb.isDirty(for: homeDomains, keys: homeKeys))
            }
        }
        .task { await sb.load() }
        .overlay {
            if sb.busy {
                BusyOverlay(title: sb.busyTitle, log: sb.log)
            } else if model.busy {
                BusyOverlay(title: L("Talking to SpringBoard…"), log: [])
            }
        }
        .animation(.easeInOut(duration: 0.18), value: model.busy)
        .animation(.easeInOut(duration: 0.18), value: sb.busy)
        .alert(Brand.name, isPresented: Binding(
            get: { model.alertMessage != nil },
            set: { if !$0 { model.alertMessage = nil } }
        )) {
            Button(L("OK")) { model.alertMessage = nil }
        } message: {
            Text(model.alertMessage ?? "")
        }
        .alert(Brand.name, isPresented: Binding(
            get: { sb.alertMessage != nil },
            set: { if !$0 { sb.alertMessage = nil; sb.suggestRespring = false } }
        )) {
            if sb.suggestRespring {
                Button(L("Refresh SpringBoard")) { sb.alertMessage = nil; sb.suggestRespring = false; app.respring() }
                Button(L("Later"), role: .cancel) { sb.alertMessage = nil; sb.suggestRespring = false }
            } else {
                Button(L("OK")) { sb.alertMessage = nil }
            }
        } message: {
            Text(sb.alertMessage ?? "")
        }
        .alert(L("Restore saved icon layout?"), isPresented: $confirmIconLayoutRestore) {
            Button(L("Restore"), role: .destructive) {
                Task { _ = await model.restoreIconLayoutBackup() }
            }
            Button(L("Cancel"), role: .cancel) {}
        } message: {
            Text(L("The current layout is saved first, so Restore Layout From Before the Last Restore can bring it back."))
        }
    }

    /// One "Home Screen" preference row, rendered the same way SpringBoardTool
    /// renders a group row.
    @ViewBuilder
    private func tweakRow(_ tweak: SBTweak) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if tweak.textField {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L(tweak.titleKey))
                        .font(.body)
                    Text(L(tweak.detailKey))
                        .font(.caption).foregroundStyle(.secondary)
                    if let options = tweak.stringOptions {
                        let picker = Picker(L(tweak.titleKey), selection: textBinding(for: tweak.key)) {
                            ForEach(options, id: \.self) { opt in
                                Text(L(opt.capitalized)).tag(opt)
                            }
                        }
                        picker.samaeAdaptivePicker().labelsHidden()
                    } else {
                        TextField(L(tweak.placeholderKey ?? "Value"), text: textBinding(for: tweak.key))
                            .textFieldStyle(.roundedBorder)
                            .autocorrectionDisabled(true)
                            .textInputAutocapitalization(.words)
                    }
                }
            } else if tweak.explicitTriState {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L(tweak.titleKey))
                        Text(L(tweak.detailKey))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    let state = sb.explicitState[tweak.key] ?? "unset"
                    Button {
                        // Cycle: unset → true → false → unset.
                        sb.explicitState[tweak.key] =
                            state == "unset" ? "true" : (state == "true" ? "false" : "unset")
                    } label: {
                        Text(verbatim: state == "unset" ? "—" : state)
                            .font(.caption.monospaced().weight(.semibold))
                            .frame(minWidth: 52)
                    }
                    .buttonStyle(SamaeActionStyle())
                    .buttonBorderShape(.capsule)
                    .tint(state == "true" ? .green : (state == "false" ? .red : .secondary))
                    .fixedSize()
                }
            } else {
                Toggle(isOn: binding(for: tweak.key)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L(tweak.titleKey))
                            .font(.body)
                        Text(L(tweak.detailKey))
                            .font(.caption).foregroundStyle(.secondary)
                        if tweak.internalOnly {
                            Text(L("iOS 27 gates this key to internal builds; customer builds may ignore it."))
                                .font(.caption2).foregroundStyle(.orange)
                        }
                    }
                }
            }
            if let spec = tweak.slider, sb.state[tweak.key] == true {
                HStack {
                    Slider(value: sliderBinding(for: tweak.key, spec: spec),
                           in: spec.minValue...spec.maxValue, step: spec.step)
                    Text(spec.isFloat
                         ? String(format: "%.2f", sb.sliderValues[tweak.key] ?? spec.defaultValue)
                            + (spec.unitKey.isEmpty ? "" : " " + L(spec.unitKey))
                         : "\(Int((sb.sliderValues[tweak.key] ?? spec.defaultValue).rounded())) \(L(spec.unitKey))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 64, alignment: .trailing)
                }
            }
        }
    }

    private func textBinding(for key: String) -> Binding<String> {
        Binding(
            get: { sb.textValues[key] ?? "" },
            set: { sb.textValues[key] = $0 }
        )
    }

    private func sliderBinding(for key: String, spec: SBSliderSpec) -> Binding<Double> {
        Binding(
            get: { sb.sliderValues[key] ?? spec.defaultValue },
            set: { sb.sliderValues[key] = $0 }
        )
    }

    private func binding(for key: String) -> Binding<Bool> {
        Binding(
            get: { sb.state[key] ?? false },
            set: { sb.state[key] = $0 }
        )
    }
}
