// SPDX-License-Identifier: GPL-3.0-only
//
//  AccessBridge.swift
//  Objective-C-callable grant over Samae's access stack, so the csstore reader
//  (CSStore) reaches files through the single access path: Terminus on
//  27.0–27.2.1 with automatic Terminus fallback, otherwise SamaeAccessCore's token fast
//  path/carrier/siriactionsd grant.
//

import Foundation

@objc(SamaeAccess)
final class SamaeAccess: NSObject {
    @objc static func grant(_ path: String) -> Bool {
        // Use an already-active Terminus session directly. In particular this
        // keeps PosterBoard's Spark/CSStore path from doing Terminus carrier
        // discovery when the kernel route is already serving file access.
        #if !WIDGET_EXTENSION
        if SamaeTerminusAccess.isActive {
            return grantThroughSharedWrapper(path)
        }
        // Terminus first on supported builds; a successful automatic start is
        // still allowed to serve this grant without the Terminus fallback.
        if SamaeTerminusAccess.shouldUseTerminus,
           SamaeTerminusAccess.ensureAccess() {
            return grantThroughSharedWrapper(path)
        }
        #endif
        return grantThroughSharedWrapper(path)
    }

    @objc static func accessRouteDescription() -> String {
        SamaeAccessCore.accessRouteDescription
    }

    private static func grantThroughSharedWrapper(_ path: String) -> Bool {
        do { try SamaeAccessCore.grant(path); return true } catch { return false }
    }
}
