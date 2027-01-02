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
import UIKit
import UniformTypeIdentifiers

/// The saved icon layout as a plist file, for Export/Import on the
/// Home Screen options page.
struct SamaeIconLayoutDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.propertyList] }
    var data: Data

    init(data: Data = Data()) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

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
        static let dockColorEnabled = "Samae.oneShot.dockColorEnabled"
        static let dockColorRed = "Samae.oneShot.dockColorRed"
        static let dockColorGreen = "Samae.oneShot.dockColorGreen"
        static let dockColorBlue = "Samae.oneShot.dockColorBlue"
        static let dockColorAlpha = "Samae.oneShot.dockColorAlpha"
        static let hidePageDots = "Samae.oneShot.hidePageDots"
        static let hidePageDotsEmpty = "Samae.oneShot.hidePageDotsEmpty"
        static let disableTodayView = "Samae.oneShot.disableTodayView"
        static let spotlightDismiss = "Samae.oneShot.spotlightDismiss"
        static let circleIconsEnabled = "Samae.oneShot.circleIconsEnabled"
        static let circleIconsRoundness = "Samae.oneShot.circleIconsRoundness"
        static let circleIconsHome = "Samae.oneShot.circleIconsHome"
        static let circleIconsDock = "Samae.oneShot.circleIconsDock"
        static let circleIconsFolders = "Samae.oneShot.circleIconsFolders"
        static let circleIconsLibrary = "Samae.oneShot.circleIconsLibrary"
        static let badgesMatchIcons = "Samae.oneShot.badgesMatchIcons"
        static let homeBadgeScalePercent = "Samae.oneShot.homeBadgeScalePercent"
        static let dockBadgeScalePercent = "Samae.oneShot.dockBadgeScalePercent"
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
    static var dockColorEnabled: Bool { bool(Key.dockColorEnabled) }
    private static func double(_ key: String, _ fallback: Double) -> Double {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: key) == nil ? fallback : defaults.double(forKey: key)
    }
    static var dockColorRed: Double { double(Key.dockColorRed, 0.12) }
    static var dockColorGreen: Double { double(Key.dockColorGreen, 0.32) }
    static var dockColorBlue: Double { double(Key.dockColorBlue, 0.55) }
    static var dockColorAlpha: Double { double(Key.dockColorAlpha, 0.85) }
    static var hidePageDots: Bool { bool(Key.hidePageDots) }
    static var hidePageDotsEmpty: Bool { bool(Key.hidePageDotsEmpty) }
    static var disableTodayView: Bool { bool(Key.disableTodayView) }
    static var spotlightDismiss: Bool { bool(Key.spotlightDismiss) }
    static var circleIconsEnabled: Bool { bool(Key.circleIconsEnabled) }
    static var circleIconsRoundness: Int {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: Key.circleIconsRoundness) == nil
            ? 100 : defaults.integer(forKey: Key.circleIconsRoundness)
    }
    private static func boolDefaultTrue(_ key: String) -> Bool {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: key) == nil ? true : defaults.bool(forKey: key)
    }
    /// Circle Icons place mask: home, Dock, open folders, App Library.
    static var circleIconsPlaces: UInt32 {
        (boolDefaultTrue(Key.circleIconsHome) ? (1 << 0) : 0) |
        (boolDefaultTrue(Key.circleIconsDock) ? (1 << 1) : 0) |
        (boolDefaultTrue(Key.circleIconsFolders) ? (1 << 2) : 0) |
        (boolDefaultTrue(Key.circleIconsLibrary) ? (1 << 3) : 0)
    }
    static var badgesMatchIcons: Bool { boolDefaultTrue(Key.badgesMatchIcons) }
    static var homeBadgeScalePercent: Int {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: Key.homeBadgeScalePercent) == nil
            ? 100 : defaults.integer(forKey: Key.homeBadgeScalePercent)
    }
    static var dockBadgeScalePercent: Int {
        let defaults = UserDefaults.standard
        return defaults.object(forKey: Key.dockBadgeScalePercent) == nil
            ? 100 : defaults.integer(forKey: Key.dockBadgeScalePercent)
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
        let dockColorEnabled = SamaeOneShotSelection.dockColorEnabled
        let dockColorRed = SamaeOneShotSelection.dockColorRed
        let dockColorGreen = SamaeOneShotSelection.dockColorGreen
        let dockColorBlue = SamaeOneShotSelection.dockColorBlue
        let dockColorAlpha = SamaeOneShotSelection.dockColorAlpha
        let hidePageDots = SamaeOneShotSelection.hidePageDots
        let hidePageDotsEmpty = SamaeOneShotSelection.hidePageDotsEmpty
        let disableTodayView = SamaeOneShotSelection.disableTodayView
        let spotlightDismiss = SamaeOneShotSelection.spotlightDismiss
        let circleIconsEnabled = SamaeOneShotSelection.circleIconsEnabled
        let circleIconsRoundness = SamaeOneShotSelection.circleIconsRoundness
        let circleIconsPlaces = SamaeOneShotSelection.circleIconsPlaces
        let dragEnabled = SamaeOneShotSelection.dragEnabled
        let dragCoefficient = SamaeOneShotSelection.dragCoefficient
        return await run {
            if let errorText = self.ensureTerminus() { return (false, errorText) }
            var error: NSString?
            let ok = SamaeTerminusApplyOneShotTweaks(
                disableAppLibrary, disableIconFlyIn, hideNewAppDots,
                zeroWakeAnimation, zeroBacklightFade, doubleTapToLock,
                hideDockBackground, dockColorEnabled,
                dockColorRed, dockColorGreen, dockColorBlue, dockColorAlpha,
                hidePageDots, hidePageDotsEmpty,
                disableTodayView, spotlightDismiss,
                circleIconsEnabled, circleIconsRoundness, circleIconsPlaces,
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

