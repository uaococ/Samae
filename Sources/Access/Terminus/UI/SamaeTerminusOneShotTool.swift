// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeTerminusOneShotTool.swift
//  Samae
//
//  One-shot SpringBoard tweaks that are not Home Screen options: wake,
//  backlight, double-tap to lock and animation speed. The Home Screen
//  one-shot switches live in HomeScreenOptionsTool. Both pages keep their
//  selections in the same AppStorage keys and Apply always sends the full
//  selection, because a tweak that is off is put back by the apply call —
//  sending only one page's switches would undo the other page's. The
//  Terminus Duo worker serves sequential sessions, so a second Apply or
//  Restore can open its own session.
//

import SwiftUI

/// AppStorage keys and stored values for every one-shot selection, shared
/// by this page and HomeScreenOptionsTool.
enum SamaeOneShotSelection {
    enum Key {
        static let disableAppLibrary = "Samae.oneShot.disableAppLibrary"
        static let disableIconFlyIn = "Samae.oneShot.disableIconFlyIn"
        static let hideNewAppDots = "Samae.oneShot.hideNewAppDots"
        static let zeroWakeAnimation = "Samae.oneShot.zeroWakeAnimation"
        static let zeroBacklightFade = "Samae.oneShot.zeroBacklightFade"
        static let doubleTapToLock = "Samae.oneShot.doubleTapToLock"
        static let hideDockBackground = "Samae.oneShot.hideDockBackground"
        static let hidePageDots = "Samae.oneShot.hidePageDots"
        static let hidePageDotsEmpty = "Samae.oneShot.hidePageDotsEmpty"
        static let disableTodayView = "Samae.oneShot.disableTodayView"
        static let circleIconsEnabled = "Samae.oneShot.circleIconsEnabled"
        static let circleIconsRoundness = "Samae.oneShot.circleIconsRoundness"
        static let dragEnabled = "Samae.oneShot.dragEnabled"
        static let dragCoefficient = "Samae.oneShot.dragCoefficient"
    }

    private static func bool(_ key: String) -> Bool {
        UserDefaults.standard.bool(forKey: key)
    }

    static var disableAppLibrary: Bool { bool(Key.disableAppLibrary) }
    static var disableIconFlyIn: Bool { bool(Key.disableIconFlyIn) }
    static var hideNewAppDots: Bool { bool(Key.hideNewAppDots) }
    static var zeroWakeAnimation: Bool { bool(Key.zeroWakeAnimation) }
    static var zeroBacklightFade: Bool { bool(Key.zeroBacklightFade) }
    static var doubleTapToLock: Bool { bool(Key.doubleTapToLock) }
    static var hideDockBackground: Bool { bool(Key.hideDockBackground) }
    static var hidePageDots: Bool { bool(Key.hidePageDots) }
    static var hidePageDotsEmpty: Bool { bool(Key.hidePageDotsEmpty) }
    static var disableTodayView: Bool { bool(Key.disableTodayView) }
    static var circleIconsEnabled: Bool { bool(Key.circleIconsEnabled) }
    static var circleIconsRoundness: Int {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: Key.circleIconsRoundness) == nil
            ? 100 : defaults.integer(forKey: Key.circleIconsRoundness)
    }
    static var dragEnabled: Bool { bool(Key.dragEnabled) }
    static var dragCoefficient: Double {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: Key.dragCoefficient) == nil
            ? 0.5 : defaults.double(forKey: Key.dragCoefficient)
    }
}

@MainActor
final class SamaeTerminusOneShotModel: ObservableObject {
    @Published var busy = false
    @Published var alertMessage: String?
    @Published var status = ""

    // Internal so HomeScreenOptionsTool's extension can run the Home Screen
    // one-shot actions (grid, icon layout backup, layout extras) through the
    // same busy/status/alert handling.
    func run(_ operation: @escaping () -> (Bool, String)) async -> Bool {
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

    func ensureTerminus() -> String? {
        guard SamaeTerminusAccess.ensureAccess() else {
            return SamaeTerminusAccess.statusText.isEmpty
                ? L("Terminus is not active.") : SamaeTerminusAccess.statusText
        }
        return nil
    }

    /// Applies the full stored selection from both pages; see the file
    /// header for why one page must not send only its own switches.
    func applyOneShot() async -> Bool {
        let disableAppLibrary = SamaeOneShotSelection.disableAppLibrary
        let disableIconFlyIn = SamaeOneShotSelection.disableIconFlyIn
        let hideNewAppDots = SamaeOneShotSelection.hideNewAppDots
        let zeroWakeAnimation = SamaeOneShotSelection.zeroWakeAnimation
        let zeroBacklightFade = SamaeOneShotSelection.zeroBacklightFade
        let doubleTapToLock = SamaeOneShotSelection.doubleTapToLock
        let hideDockBackground = SamaeOneShotSelection.hideDockBackground
        let hidePageDots = SamaeOneShotSelection.hidePageDots
        let hidePageDotsEmpty = SamaeOneShotSelection.hidePageDotsEmpty
        let disableTodayView = SamaeOneShotSelection.disableTodayView
        let circleIconsEnabled = SamaeOneShotSelection.circleIconsEnabled
        let circleIconsRoundness = SamaeOneShotSelection.circleIconsRoundness
        let dragEnabled = SamaeOneShotSelection.dragEnabled
        let dragCoefficient = SamaeOneShotSelection.dragCoefficient
        return await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusApplyOneShotTweaks(
                disableAppLibrary, disableIconFlyIn, hideNewAppDots,
                zeroWakeAnimation, zeroBacklightFade, doubleTapToLock,
                hideDockBackground, hidePageDots, hidePageDotsEmpty,
                disableTodayView, circleIconsEnabled, circleIconsRoundness,
                dragEnabled, dragCoefficient, &error)
            return ok
                ? (true, L("One-shot tweaks applied."))
                : (false, (error as String?) ?? L("SpringBoard did not accept the tweaks."))
        }
    }

    func undoOneShot() async -> Bool {
        await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusUndoOneShotTweaks(&error)
            return ok
                ? (true, L("One-shot tweaks restored."))
                : (false, (error as String?) ?? L("SpringBoard did not restore the tweaks."))
        }
    }
}

struct SamaeTerminusOneShotTool: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @StateObject private var model = SamaeTerminusOneShotModel()

    @AppStorage(SamaeOneShotSelection.Key.zeroWakeAnimation) private var zeroWakeAnimation = false
    @AppStorage(SamaeOneShotSelection.Key.zeroBacklightFade) private var zeroBacklightFade = false
    @AppStorage(SamaeOneShotSelection.Key.doubleTapToLock) private var doubleTapToLock = false
    @AppStorage(SamaeOneShotSelection.Key.dragEnabled) private var dragEnabled = false
    @AppStorage(SamaeOneShotSelection.Key.dragCoefficient) private var dragCoefficient = 0.5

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

            Section {
                Toggle(L("Zero Wake Animation"), isOn: $zeroWakeAnimation)
                Toggle(L("Zero Backlight Fade"), isOn: $zeroBacklightFade)
                Toggle(L("Double-Tap to Lock"), isOn: $doubleTapToLock)
                Toggle(L("Drag Coefficient"), isOn: $dragEnabled)
                if dragEnabled {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(L("Animation speed"))
                            Spacer()
                            Text(String(format: "%.2f", dragCoefficient))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $dragCoefficient, in: 0.01...2.0, step: 0.01)
                    }
                    Text(L("1.00 is stock speed; 0.50 is about twice as fast."))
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
        }
        .navigationTitle(L("One-Shot Tweaks"))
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
    }
}
