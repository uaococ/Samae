// SPDX-License-Identifier: GPL-3.0-only
//
//  OTAStore.swift
//  Blocks or restores iOS over-the-air software updates.
//
//  The preference-plist layer, applied from the OTA tool together with the
//  update-daemon layer (SamaeDaemonStore, launchd's disabled.plist) and the
//  Apple TV profile layer below:
//         /var/mobile/Library/Preferences/com.apple.softwareupdateservicesd.plist
//         /var/mobile/Library/Preferences/com.apple.MobileSoftwareUpdate.plist
//       The SUQueryCustomerBuilds key is set to NO when blocking and to YES
//       when restoring. iOS checks this before contacting the catalog. An
//       explicit YES (not a bare removal) is used to restore, because cfprefsd
//       caches the domain and re-flushes its old NO over a plain key removal,
//       which left the block impossible to reverse.
//
//  Based on public-domain OTA disable logic.
//

import Foundation

enum OTAStore {
    static let suQueryCustomerBuilds = "SUQueryCustomerBuilds"
    static let otaPrefs: [PlistDomain] = [.softwareUpdateServices, .mobileSoftwareUpdate]

    /// True when BOTH preference plists currently have SUQueryCustomerBuilds=NO.
    static var isPrefsBlocked: Bool {
        otaPrefs.allSatisfy {
            (PlistStore.shared.value(forKey: suQueryCustomerBuilds, domain: $0) as? NSNumber)?.boolValue == false
        }
    }

    /// Apply the OTA block: write SUQueryCustomerBuilds=NO to both prefs
    /// plists. Returns true when both writes stuck. Throws on fatal IO failure.
    static func block(log: @escaping (String) -> Void) throws -> Bool {
        var prefsOK = true
        for domain in otaPrefs {
            do {
                let reverted = try PlistStore.shared.write(
                    domain, changes: [suQueryCustomerBuilds: NSNumber(value: false)], log: log)
                if reverted { prefsOK = false }
            } catch { prefsOK = false; log("prefs \(domain.rawValue): \(error)") }
        }
        return prefsOK
    }

    /// Clear the OTA block: write SUQueryCustomerBuilds=YES to both prefs.
    static func unblock(log: @escaping (String) -> Void) throws -> Bool {
        var prefsOK = true
        for domain in otaPrefs {
            do {
                // Write an explicit YES rather than removing the key: cfprefsd
                // re-flushes its cached NO over a bare removal within a second,
                // so a plain delete leaves the device still blocked.
                let reverted = try PlistStore.shared.write(
                    domain, changes: [suQueryCustomerBuilds: NSNumber(value: true)], log: log)
                if reverted { prefsOK = false }
            } catch { prefsOK = false; log("prefs \(domain.rawValue): \(error)") }
        }
        return prefsOK
    }

    // MARK: - Apple TV (tvOS seed) MobileAsset profile

    /// Redirects MobileAsset to a tvOS seed catalog (and sets the companion
    /// seed/audience keys) so iOS finds no applicable OTA. Mirrors the Apple TV
    /// beta configuration profile.
    static let tvSeedURL = "https://mesu.apple.com/assets/tvOS26DeveloperSeed"
    static let tvAssetAudience = "0fded8f8-415e-4dd2-8924-02fd0fcd4f74"

    static var tvProfileChanges: [PlistDomain: [String: Any]] {
        [
            .globalPreferences: ["SeedGroup": "PublicBeta"],
            .seeding: ["SeedProgram": "AppleSeed"],
            .feedbackAssistant: ["SBIconVisibility": NSNumber(value: true)],
            .mobileAsset: [
                "MobileAssetAssetAudience": tvAssetAudience,
                "MobileAssetSUAllowOSVersionChange": NSNumber(value: false),
                "MobileAssetSUAllowSameVersionFullReplacement": NSNumber(value: false),
                "MobileAssetServerURL-com.apple.MobileAsset.MobileSoftwareUpdate.UpdateBrain": tvSeedURL,
                "MobileAssetServerURL-com.apple.MobileAsset.RecoveryOSUpdate": tvSeedURL,
                "MobileAssetServerURL-com.apple.MobileAsset.RecoveryOSUpdateBrain": tvSeedURL,
                "MobileAssetServerURL-com.apple.MobileAsset.SoftwareUpdate": tvSeedURL,
            ],
        ]
    }

    /// True when the MobileAsset SoftwareUpdate server URL points at a tvOS seed.
    static var isTVProfileBlocked: Bool {
        let key = "MobileAssetServerURL-com.apple.MobileAsset.SoftwareUpdate"
        return (PlistStore.shared.value(forKey: key, domain: .mobileAsset) as? String)?
            .localizedCaseInsensitiveContains("tvos") == true
    }

    /// Applies (or removes) the Apple TV profile across its four domains.
    /// Returns true when every write stuck. Throws on fatal IO failure.
    @discardableResult
    static func applyTVProfile(_ enable: Bool, log: @escaping (String) -> Void) throws -> Bool {
        var ok = true
        for (domain, keys) in tvProfileChanges {
            var changes: [String: Any?] = [:]
            for (k, v) in keys {
                // updateValue keeps a nil value in the dict (subscript = nil would
                // drop the key, so unblock would send PlistStore nothing to clear).
                let val: Any? = enable ? v : nil
                changes.updateValue(val, forKey: k)
            }
            do {
                let reverted = try PlistStore.shared.write(domain, changes: changes, log: log)
                if reverted && enable { ok = false }
            } catch { ok = false; log("\(domain.rawValue): \(error)") }
        }
        return ok
    }
}
