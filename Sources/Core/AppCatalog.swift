// SPDX-License-Identifier: GPL-3.0-only
//
//  AppCatalog.swift
//  Installed-app info from the LaunchServices CoreServicesStore (CSStore), read
//  through Samae's own SamaeAccessCore access. Replaces LSApplicationWorkspace, which
//  iOS 27 returns nothing from for a sandboxed app.
//

import Foundation

enum AppCatalog {
    struct Entry {
        let bundleID: String
        let name: String
        let containerUUID: String?   // the app's *bundle* container UUID
    }

    private static let lock = NSLock()
    private static var cache: [Entry]?
    private static var containerCache: [String: String]?

    /// Every user app from the LaunchServices store. Empty when the store can't
    /// be located/read. Caches the first successful read. Call off the main
    /// thread — locating the store can take a moment.
    static func entries() -> [Entry] {
        lock.lock(); let cached = cache; lock.unlock()
        if let cached { return cached }
        var out: [Entry] = []
        if let apps = try? CSStore.shared.loadApps() {
            for a in apps where !a.bundleID.isEmpty {
                out.append(Entry(bundleID: a.bundleID, name: a.name,
                                 containerUUID: a.containerUUID.isEmpty ? nil : a.containerUUID))
            }
        }
        if !out.isEmpty {
            let containers = CSStore.shared.containerBundleIDs
            lock.lock()
            cache = out
            containerCache = containers
            lock.unlock()
        }
        return out
    }

    /// bundleID → display name.
    static func nameByBundleID() -> [String: String] {
        Dictionary(entries().map { ($0.bundleID, $0.name) }, uniquingKeysWith: { a, _ in a })
    }

    static func name(for bundleID: String) -> String? { nameByBundleID()[bundleID] }

    /// Container path -> bundle id for app data and extension containers,
    /// read from the LaunchServices records. Used when a container's own
    /// identifier attribute is unavailable or root-only.
    static func containerBundleIDs() -> [String: String] {
        lock.lock(); let cached = containerCache; lock.unlock()
        if let cached { return cached }
        _ = entries()
        lock.lock(); let value = containerCache; lock.unlock()
        return value ?? [:]
    }
}
