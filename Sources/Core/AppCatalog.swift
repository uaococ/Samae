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

    static func friendlyName(for bundleID: String) -> String {
        let known: [String: String] = [
            "com.tencent.xin": "WeChat",
            "com.tencent.mqq": "QQ",
            "com.alipay.iphoneclient": "Alipay",
            "com.ss.iphone.ugc.Aweme": "Douyin",
            "com.zhiliaoapp.musically": "TikTok",
            "com.xingin.discover": "Xiaohongshu",
            "tv.danmaku.bilianime": "Bilibili",
            "com.taobao.taobao4iphone": "Taobao",
            "com.360buy.jdmobile": "JD",
            "com.sina.weibo": "Weibo",
            "com.netease.cloudmusic": "NetEase Music",
            "com.tencent.QQMusic": "QQ Music",
            "com.autonavi.amap": "Amap",
            "com.baidu.map": "Baidu Maps",
            "ph.telegra.Telegraph": "Telegram",
            "com.atebits.Tweetie2": "X",
            "com.burbn.instagram": "Instagram",
            "com.google.ios.youtube": "YouTube",
            "com.apple.Preferences": "Settings",
            "com.apple.mobilephone": "Phone",
            "com.apple.MobileSMS": "Messages",
            "com.apple.mobilesafari": "Safari",
            "com.apple.mobileslideshow": "Photos",
            "com.apple.camera": "Camera",
            "com.apple.Music": "Music",
            "com.apple.AppStore": "App Store",
            "com.apple.Passbook": "Wallet",
            "com.apple.mobilemail": "Mail",
            "com.apple.mobilenotes": "Notes",
            "com.apple.mobilecal": "Calendar",
            "com.apple.mobiletimer": "Clock",
            "com.apple.weather": "Weather",
            "com.apple.Maps": "Maps",
            "com.apple.DocumentsApp": "Files",
            "com.apple.shortcuts": "Shortcuts",
            "com.apple.calculator": "Calculator",
            "com.apple.Health": "Health",
            "com.apple.facetime": "FaceTime",
            "com.apple.MobileAddressBook": "Contacts",
            "com.google.Tachyon": "Google Meet",
        ]
        // 0) Corrections for apps whose system/bundle name is wrong or ugly.
        let overrides: [String: String] = [
            "com.apple.MobileStore": "iTunes Store",
        ]
        if let fixed = overrides[bundleID] { return fixed }
        // 1) LaunchServices display name (LSApplicationWorkspace), when available.
        if let ls = AppCatalog.name(for: bundleID), !ls.isEmpty { return ls }
        // 2) The real name read from the app's bundle Info.plist as a fallback.
        if let real = displayNameMap()[bundleID], !real.isEmpty { return real }
        // 3) Small curated list, for the few apps whose raw bundle name is ugly.
        if let name = known[bundleID] {
            if let dot = name.range(of: " · ") { return String(name[..<dot.lowerBound]) }
            return name
        }
        // 4) Last resort: prettify the final bundle-id component.
        let last = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
        return last.isEmpty ? bundleID : last.prefix(1).uppercased() + last.dropFirst()
    }

    /// bundleID → real display name, read once from every app bundle's
    /// Info.plist and cached for the session. Scans the system app folder and
    /// the user-app containers, reading each `<App>.app/Info.plist` through SamaeAccessCore.
    private static var displayNameCache: [String: String]?
    static func displayNameMap() -> [String: String] {
        if let cached = displayNameCache { return cached }
        let fm = FileManager.default
        var map: [String: String] = [:]

        func scanApp(_ appDir: String) {
            let infoPath = appDir + "/Info.plist"
            try? SamaeAccessCore.grant(appDir)
            let data: Data?
            if let viaSamaeAccessCore = (try? SamaeAccessCore.readOptional(infoPath)) ?? nil { data = viaSamaeAccessCore }
            else { data = try? Data(contentsOf: URL(fileURLWithPath: infoPath)) }
            guard let data,
                  let info = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let bid = info["CFBundleIdentifier"] as? String, map[bid] == nil
            else { return }
            let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
            if let name, !name.isEmpty { map[bid] = name }
        }

        for root in ["/Applications", "/private/var/containers/Bundle/Application"] {
            try? SamaeAccessCore.grant(root)
            guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for entry in entries {
                let base = root + "/" + entry
                if entry.hasSuffix(".app") { scanApp(base); continue }
                // User-app container (a UUID folder): find the .app inside it.
                try? SamaeAccessCore.grant(base)
                if let inner = try? fm.contentsOfDirectory(atPath: base) {
                    for i in inner where i.hasSuffix(".app") { scanApp(base + "/" + i) }
                }
            }
        }
        displayNameCache = map
        return map
    }

}
