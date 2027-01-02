// SPDX-License-Identifier: GPL-3.0-only
//
//  IconThemeStore.swift
//  Icon themes replace real app icons through Terminus. WebClip records
//  written by older versions are only restored/removed here; new WebClips
//  are never created.
//

import Foundation
import UIKit
import Darwin

enum IconThemeError: LocalizedError {
    case invalidInput(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .invalidInput(let s): return s
        case .io(let s): return L("Read/write failed: ") + s
        }
    }
}

/// One icon from a theme repo or folder, ready to apply as a real icon.
struct IconImport: Identifiable {
    let id: String
    var title: String
    let png: Data
}

struct HomeScreenApp: Identifiable, Hashable {
    let bundleID: String
    let displayName: String

    var id: String { bundleID }
}

/// How a themed icon is installed. Existing records omitted this field and
/// therefore decode as WebClips. Terminus mode replaces the app's actual icon
/// instead of writing Apple's protected WebClips storage class.
enum ThemedIconEngine: String, Codable {
    case webClip
    case terminusRealIcon
}

struct ThemedIconRecord: Identifiable, Codable, Equatable {
    let id: UUID
    let bundleID: String
    let webclipID: String
    let title: String
    let hideOriginal: Bool
    let createdAt: Date
    // Older records only saved the requested mode, not what each layout contained.
    var replacedLayouts: [String]? = nil
    /// Optional so records written before Terminus icon mode still decode.
    var engine: ThemedIconEngine? = nil

    var usesTerminusRealIcon: Bool { engine == .terminusRealIcon }
}

final class IconThemeStore {
    static let shared = IconThemeStore()

    private let fm = FileManager.default
    private let libraryRoot = "/private/var/mobile/Library"
    private let webClipsDir = "/private/var/mobile/Library/WebClips"
    private let iconStatePath = "/private/var/mobile/Library/SpringBoard/IconState.plist"
    private let desiredIconStatePath = "/private/var/mobile/Library/SpringBoard/DesiredIconState.plist"

    private var baseDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Samae/IconTheme", isDirectory: true)
    }

    private var backupsDir: URL {
        baseDir.appendingPathComponent("Backups", isDirectory: true)
    }

    private var thumbnailsDir: URL {
        baseDir.appendingPathComponent("Thumbnails", isDirectory: true)
    }

    private var recordsURL: URL {
        baseDir.appendingPathComponent("records.json")
    }



    // MARK: - Records & Thumbnails

    func loadRecords() -> [ThemedIconRecord] {
        (try? readRecords()) ?? []
    }

    /// A failed read must never turn into an empty list during a mutation.
    fileprivate func readRecords() throws -> [ThemedIconRecord] {
        guard let data = try StoredFile.readIfPresent(recordsURL) else {
            return []
        }
        let list = try JSONDecoder().decode([ThemedIconRecord].self, from: data)
        guard list.allSatisfy({ !$0.webclipID.isEmpty && !$0.webclipID.contains("/") }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return list.sorted { $0.createdAt > $1.createdAt }
    }

    private func saveRecords(_ records: [ThemedIconRecord]) throws {
        try fm.createDirectory(at: baseDir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(records)
        try data.write(to: recordsURL, options: .atomic)
    }

    func thumbnailData(for record: ThemedIconRecord) -> Data? {
        let url = thumbnailsDir.appendingPathComponent("\(record.webclipID).png")
        return try? Data(contentsOf: url)
    }

    private func saveThumbnail(_ pngData: Data, webclipID: String) {
        try? fm.createDirectory(at: thumbnailsDir, withIntermediateDirectories: true)
        let url = thumbnailsDir.appendingPathComponent("\(webclipID).png")
        try? pngData.write(to: url, options: .atomic)
    }

    private func removeThumbnail(webclipID: String) {
        let url = thumbnailsDir.appendingPathComponent("\(webclipID).png")
        try? fm.removeItem(at: url)
    }

    // MARK: - Scan Home Screen Apps from IconState.plist

    func scanHomeScreenApps() throws -> [HomeScreenApp] {
        try SamaeAccessCore.grant(libraryRoot)
        guard let data = fm.contents(atPath: iconStatePath),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = obj as? [String: Any] else {
            throw IconThemeError.io("IconState.plist could not be read")
        }
        var found: [String] = []
        var seen = Set<String>()

        func collect(_ value: Any?) {
            if let str = value as? String {
                // Skip WebClip 32-hex IDs; keep standard reverse-DNS bundle IDs.
                if str.contains("."), seen.insert(str).inserted {
                    found.append(str)
                }
            } else if let arr = value as? [Any] {
                for item in arr { collect(item) }
            } else if let d = value as? [String: Any] {
                if let sub = d["iconLists"] { collect(sub) }
            }
        }

        collect(dict["buttonBar"])
        collect(dict["iconLists"])

        return found.map { id in
            HomeScreenApp(bundleID: id, displayName: Self.friendlyName(for: id))
        }
    }

    // MARK: - Apply Custom Icon

    func apply(bundleID: String, title: String, iconPNG: Data, hideOriginal: Bool,
               log: (String) -> Void) throws -> ThemedIconRecord {
        let cleanID = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanID.isEmpty, cleanID.contains(".") else {
            throw IconThemeError.invalidInput(L("Enter a valid Bundle ID (for example com.tencent.xin)."))
        }
        guard !cleanTitle.isEmpty else {
            throw IconThemeError.invalidInput(L("Enter a display name for the icon."))
        }
        if !SamaeTerminusAccess.isActive {
            _ = SamaeTerminusAccess.ensureAccess()
        }
        guard SamaeTerminusAccess.isActive else {
            throw IconThemeError.io(L("Terminus is not active."))
        }
        return try applyTerminusRealIcon(
            bundleID: cleanID, title: cleanTitle, iconPNG: iconPNG,
            hideOriginal: hideOriginal, log: log)
    }

    // MARK: - Terminus-native app icon

    /// Writes the theme icon into the app's own Assets.car through Terminus,
    /// then invalidates IconServices. This avoids the WebClips storage class
    /// (and therefore the Terminus service) entirely.
    private func applyTerminusRealIcon(bundleID: String, title: String, iconPNG: Data,
                                       hideOriginal: Bool, log: (String) -> Void) throws -> ThemedIconRecord {
        guard let image = UIImage(data: iconPNG), let cgImage = image.cgImage else {
            throw IconThemeError.io(L("Could not decode the theme icon."))
        }
        var records = try readRecords()
        if let existing = records.first(where: { $0.bundleID == bundleID }),
           !existing.usesTerminusRealIcon {
            throw IconThemeError.io(L("Restore the existing WebClip icon for this app before switching it to a Terminus real icon."))
        }

        // Replace the dark and tinted-ready appearance with the same theme
        // image too. Apps that ship a dark AppIcon otherwise stay stock in
        // dark mode (the variant only worked in light mode).
        let feedback = SamaeTerminusAppIconApply.apply(
            bundleID: bundleID, light: cgImage, dark: cgImage)
        guard feedback.kind == .success else {
            throw IconThemeError.io(Self.feedbackMessage(feedback))
        }
        log("Terminus replaced \(bundleID)'s real app icon (no WebClip or Terminus grant)")
        if hideOriginal == false {
            log("Terminus real icons replace the original in place; hide-original does not apply")
        }

        let previous = records.first { $0.bundleID == bundleID }
        let iconID = previous?.webclipID
            ?? ("terminus-" + UUID().uuidString.replacingOccurrences(of: "-", with: ""))
        var record = ThemedIconRecord(
            id: previous?.id ?? UUID(),
            bundleID: bundleID,
            webclipID: iconID,
            title: title,
            hideOriginal: true,
            createdAt: Date()
        )
        record.engine = .terminusRealIcon
        records.removeAll { $0.bundleID == bundleID }
        records.insert(record, at: 0)
        try saveRecords(records)
        saveThumbnail(iconPNG, webclipID: iconID)
        return record
    }

    private static func feedbackMessage(_ feedback: ToolOperationFeedback) -> String {
        let parts = [feedback.title, feedback.detail ?? ""].filter { !$0.isEmpty }
        return parts.isEmpty ? L("Terminus could not update the app icon.") : parts.joined(separator: " · ")
    }

    // MARK: - Restore Single / All

    func restore(_ record: ThemedIconRecord, log: (String) -> Void) throws {
        if record.usesTerminusRealIcon {
            var records = try readRecords()
            guard records.contains(where: {
                $0.id == record.id && $0.bundleID == record.bundleID && $0.usesTerminusRealIcon
            }) else {
                throw CocoaError(.fileReadNoSuchFile)
            }
            let feedback = SamaeTerminusAppIconApply.restore(bundleID: record.bundleID)
            guard feedback.kind == .success else {
                throw IconThemeError.io(Self.feedbackMessage(feedback))
            }
            records.removeAll { $0.id == record.id && $0.usesTerminusRealIcon }
            try saveRecords(records)
            removeThumbnail(webclipID: record.webclipID)
            log("restored \(record.bundleID)'s original app icon through Terminus")
            return
        }

        try SamaeAccessCore.grant(libraryRoot)
        let clipDir = "\(webClipsDir)/\(record.webclipID).webclip"
        var records = try readRecords()
        guard let current = records.first(where: { $0.id == record.id && $0.webclipID == record.webclipID }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        try updateLayouts(bundle: current.bundleID, clip: current.webclipID,
                          previous: current, hide: nil)

        try removeWebClipDirectory(clipDir)
        log("removed \(record.webclipID).webclip")
        records.removeAll { $0.id == record.id }
        try saveRecords(records)
        removeThumbnail(webclipID: record.webclipID)
    }

    func restoreAll(log: (String) -> Void) throws {
        for record in try readRecords() {
            try restore(record, log: log)
        }
    }

    // MARK: - IconState.plist Helpers

    /// Only the secondary layout may be absent. Decode both before any edits.
    private func layouts() throws -> [(String, Data, [String: Any])] {
        var result: [(String, Data, [String: Any])] = []
        for path in [iconStatePath, desiredIconStatePath] {
            let url = URL(fileURLWithPath: path)
            guard let data = try StoredFile.readIfPresent(url) else {
                if path == iconStatePath {
                    throw CocoaError(.fileReadNoSuchFile)
                }
                continue
            }
            result.append((path, data, try StoredFile.dictionary(data, at: url)))
        }
        return result
    }

    /// A nil mode removes only the managed clip, preserving later user edits.
    private func updateLayouts(
        bundle: String, clip: String, previous: ThemedIconRecord?, hide: Bool?,
        commit: ([String]) throws -> Void = { _ in }
    ) throws {
        var replaced: [String] = []
        var writes: [(path: String, original: Data, edited: Data)] = []
        for (path, original, layout) in try layouts() {
            let name = (path as NSString).lastPathComponent
            let displaced: Bool
            if let known = previous?.replacedLayouts {
                displaced = known.contains(name)
            } else if previous?.hideOriginal == true {
                // Infer legacy placement from the snapshot only if it exists.
                let url = backupsDir.appendingPathComponent(name)
                if let bytes = try StoredFile.readIfPresent(url) {
                    displaced = IconLayout.contains(bundle, in: try StoredFile.dictionary(bytes, at: url))
                } else {
                    displaced = true
                }
            } else {
                displaced = false
            }
            var edited = layout
            if IconLayout.update(&edited, bundle: bundle, clip: clip,
                                 wasReplaced: displaced, hideOriginal: hide) {
                replaced.append(name)
            }
            let bytes = try PropertyListSerialization.data(fromPropertyList: edited, format: .binary, options: 0)
            writes.append((path, original, bytes))
        }
        // Keep both layouts recoverable until the record has also been saved.
        var attempted = 0
        do {
            for write in writes {
                attempted += 1
                try writeRawFile(write.path, data: write.edited)
            }
            try commit(replaced)
        } catch {
            for write in writes.prefix(attempted).reversed() {
                try? writeRawFile(write.path, data: write.original)
            }
            throw error
        }
    }

    // MARK: - Low-level File Helpers

    private func writeRawFile(_ path: String, data: Data) throws {
        var fd = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
        if fd < 0, errno == EPERM || errno == EACCES, SamaeAccessCore.isStorageClassPath(path) {
            try? SamaeAccessCore.grant((path as NSString).deletingLastPathComponent)
            fd = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
        }
        guard fd >= 0 else {
            throw IconThemeError.io("\((path as NSString).lastPathComponent): \(String(cString: strerror(errno)))")
        }
        defer { close(fd) }
        var ok = true
        data.withUnsafeBytes { raw in
            var remaining = raw.count
            var base = raw.baseAddress
            while remaining > 0 {
                let n = Darwin.write(fd, base, remaining)
                if n <= 0 { ok = false; break }
                remaining -= n
                base = base?.advanced(by: n)
            }
        }
        if !ok || fsync(fd) != 0 {
            throw IconThemeError.io("write \((path as NSString).lastPathComponent): \(String(cString: strerror(errno)))")
        }
    }

    private func removeWebClipDirectory(_ dir: String) throws {
        guard fm.fileExists(atPath: dir) else { return }
        // Make sure the sandbox lease covers both the parent and the clip itself,
        // otherwise the delete silently fails on iOS 27.
        try? SamaeAccessCore.grant(webClipsDir)
        try? SamaeAccessCore.grant(dir)
        do {
            try fm.removeItem(atPath: dir)
            return
        } catch CocoaError.fileNoSuchFile {
            // A prior attempt may have removed this clip before saving the records.
            return
        } catch {
            // FileManager deletes through the app sandbox, which the WebClips
            // grant does not always cover, so it fails with a permission error.
            // Empty the clip through Terminus (deepest first), then rmdir the
            // directory with a direct syscall: the consumed sandbox extension is
            // process-wide, so rmdir()/unlink() see the access FileManager lacks.
            if let subs = try? fm.subpathsOfDirectory(atPath: dir) {
                for sub in subs.sorted(by: >) {
                    let full = dir + "/" + sub
                    var st = stat()
                    if lstat(full, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR {
                        _ = rmdir(full)
                    } else {
                        try? SamaeAccessCore.remove(full)
                    }
                }
            }
            try? SamaeAccessCore.grant(webClipsDir)
            if rmdir(dir) == 0 || !fm.fileExists(atPath: dir) { return }
            // Last resort through FileManager.
            try? fm.removeItem(atPath: dir)
            if fm.fileExists(atPath: dir) {
                throw IconThemeError.io(L("Couldn't remove the WebClip. Reboot the device and try the restore again."))
            }
        }
    }

    // MARK: - Friendly App Name Lookup

    /// Bundle IDs of apps installed on this device: the home-screen scan plus the
    /// LaunchServices store (CSStore). Empty-tolerant — callers skip filtering
    /// rather than block every icon when nothing is found.
    static func installedBundleIDs() -> Set<String> {
        var ids = Set<String>()

        // Primary, always-available source: the real app bundle IDs already on
        // this device, read from IconState.plist (home screens, folders, dock)
        // through the same Terminus access the icon tool uses. This does not need
        // any private entitlement.
        if let apps = try? shared.scanHomeScreenApps() {
            for app in apps where app.bundleID.contains(".") {
                ids.insert(app.bundleID)
            }
        }

        // Union with the LaunchServices store (CSStore): adds installed apps that
        // aren't currently on a home screen. Empty when the store can't be read.
        for bid in AppCatalog.nameByBundleID().keys where bid.contains(".") { ids.insert(bid) }
        return ids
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
    /// the user-app containers, reading each `<App>.app/Info.plist` through the
    /// same Terminus access the icon tool already uses.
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

    /// A URL that relaunches the real app if the WebClip ever falls back to its
    /// URL instead of its ApplicationBundleIdentifier (some system apps do).
    /// Known app schemes keep the icon opening the app, never a web page.
    /// Bundle IDs the user excluded from theming. Clock and Calendar are
    /// excluded by default because their icons animate (seconds hand, date).
    static let clockBundleID = "com.apple.mobiletimer"
    static let calendarBundleID = "com.apple.mobilecal"

    static func isThemeSkipEnabled(_ key: String) -> Bool {
        let d = UserDefaults.standard
        return d.object(forKey: key) == nil ? true : d.bool(forKey: key)
    }

    static var themeSkippedBundleIDs: Set<String> {
        var set = Set<String>()
        if isThemeSkipEnabled("Samae.skipClockTheme") { set.insert(clockBundleID) }
        if isThemeSkipEnabled("Samae.skipCalendarTheme") { set.insert(calendarBundleID) }
        return set
    }

}

@MainActor
final class IconThemeModel: ObservableObject {
    @Published var records: [ThemedIconRecord] = []
    @Published var homeApps: [HomeScreenApp] = []
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var log: [String] = []
    @Published var alertMessage: String?
    @Published var offerRespring = false

    init() {
        records = IconThemeStore.shared.loadRecords()
    }

    func refreshApps() async {
        let apps: [HomeScreenApp] = await Task.detached(priority: .userInitiated) {
            (try? IconThemeStore.shared.scanHomeScreenApps()) ?? []
        }.value
        homeApps = apps
        records = IconThemeStore.shared.loadRecords()
    }

    func apply(bundleID: String, title: String, iconPNG: Data, hideOriginal: Bool) async {
        let icon = IconImport(id: bundleID, title: title, png: iconPNG)
        await applyBatch([icon], hideOriginal: hideOriginal)
    }

    /// Serialize writes to the same layouts. Continue past a failed icon and keep
    /// earlier records restorable; every failure is reported at the end.
    func applyBatch(_ icons: [IconImport], hideOriginal: Bool) async {
        guard !busy, !icons.isEmpty else { return }
        busy = true
        log = []
        offerRespring = false
        let collector = LineCollector(tag: "icons")

        // Only theme apps that are actually installed, so a large theme does not
        // theme apps the user does not own. If the install list is
        // unavailable, fall open and apply everything.
        let installed = await Task.detached(priority: .userInitiated) {
            IconThemeStore.installedBundleIDs()
        }.value
        var targets: [IconImport]
        var skipped = 0
        if installed.isEmpty {
            targets = icons
        } else {
            targets = icons.filter { installed.contains($0.id) }
            skipped = icons.count - targets.count
            if skipped > 0 { collector.add("skipped \(skipped) icon(s) for apps not installed") }
        }
        // Apps the user chose to leave untouched (Clock/Calendar update their
        // icons live, so theming would freeze them).
        let excluded = IconThemeStore.themeSkippedBundleIDs
        if !excluded.isEmpty {
            let before = targets.count
            targets = targets.filter { !excluded.contains($0.id) }
            let n = before - targets.count
            if n > 0 {
                skipped += n
                collector.add("skipped \(n) excluded app icon(s)")
            }
        }
        guard !targets.isEmpty else {
            busy = false
            log = collector.snapshot
            alertMessage = L("None of the theme's icons match apps installed on this device.")
            return
        }

        var completed = 0
        var failures: [String] = []
        for (index, icon) in targets.enumerated() {
            busyTitle = L("Replacing app icon through Terminus…")
                + " \(index + 1)/\(targets.count)"
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    try IconThemeStore.shared.apply(
                        bundleID: icon.id, title: icon.title, iconPNG: icon.png,
                        hideOriginal: hideOriginal, log: { collector.add($0) }
                    )
                }.value
                completed += 1
            } catch {
                let message = L("Failed: ") + icon.id + " · " + error.localizedDescription
                collector.add(message)
                failures.append(message)
            }
        }
        await refreshApps()
        busy = false
        log = collector.snapshot
        if failures.isEmpty {
            offerRespring = true
            let note = skipped > 0 ? String(format: L("Applied %d icon(s); skipped %d not installed. "), completed, skipped) : ""
            alertMessage = note
                + L("App icon replaced through Terminus. Refresh SpringBoard to see it on your Home Screen.")
        } else {
            offerRespring = completed > 0
            alertMessage = "\(completed)/\(targets.count) · " + failures.joined(separator: "\n")
        }
    }

    func restore(_ record: ThemedIconRecord) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Restoring…")
        log = []
        let collector = LineCollector(tag: "icons")
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try IconThemeStore.shared.restore(record, log: { collector.add($0) })
                return .success(())
            } catch {
                collector.add("❌ \(error.localizedDescription)")
                return .failure(error)
            }
        }.value
        busy = false
        log = collector.snapshot
        records = IconThemeStore.shared.loadRecords()
        switch result {
        case .success:
            offerRespring = true
            alertMessage = L("Original app icon restored. Refresh SpringBoard to apply.")
        case .failure(let error):
            offerRespring = false
            alertMessage = L("Failed: ") + error.localizedDescription
        }
    }

    func restoreAll() async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Restoring…")
        log = []
        let collector = LineCollector(tag: "icons")
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                try IconThemeStore.shared.restoreAll(log: { collector.add($0) })
                return .success(())
            } catch {
                collector.add("❌ \(error.localizedDescription)")
                return .failure(error)
            }
        }.value
        busy = false
        log = collector.snapshot
        records = IconThemeStore.shared.loadRecords()
        switch result {
        case .success:
            offerRespring = true
            alertMessage = L("Custom icons removed. Refresh SpringBoard to apply.")
        case .failure(let error):
            offerRespring = false
            alertMessage = L("Failed: ") + error.localizedDescription
        }
    }
}
