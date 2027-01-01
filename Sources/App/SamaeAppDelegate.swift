// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeAppDelegate.swift
//  Samae

import UIKit

@MainActor
final class SamaeAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        SamaeTerminusLifecycle.shared.install()
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        SamaeTerminusLifecycle.shared.applicationWillTerminate()
    }
}
