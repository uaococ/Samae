// SPDX-License-Identifier: GPL-3.0-only
//
//  DialerThemeStore.swift
//  Replaces the Phone dialer key artwork in the MobilePhone app's
//  TelephonyUI cache. All protected I/O goes through SamaeAccessCore, and the original
//  key images are backed up before the first change.
//
//  Layout of the cache (one per key, several appearance variants):
//    <phone-container>/Library/Caches/TelephonyUI-10/
//        en-1---mask.png  en-1---white.png  en-1--hi-mask.png  en-1--hi-white.png
//        en-2-A B C--mask.png ...  (mask = light, white = dark, "hi" = bold)
//

import Foundation
import UIKit
import Darwin

enum DialerThemeError: LocalizedError {
    case containerNotFound
    case cacheEmpty
    case io(String)

    var errorDescription: String? {
        switch self {
        case .containerNotFound:
            return L("Could not find the Phone app's dialer cache. Open the Phone app once, then try again.")
        case .cacheEmpty:
            return L("No dialer key images were found to theme.")
        case .io(let s):
            return L("Read/write failed: ") + s
        }
    }
}

/// One dialpad key and the token that appears in its file names.
struct DialerKey: Identifiable, Hashable {
    let id: String        // "1", "2" … "0", "*", "#"
    let token: String     // "-1-", "-2-A B C" …  (matches the file-name middle)
    var display: String { id }
}

enum DialerThemeStore {
    static let keys: [DialerKey] = [
        .init(id: "1", token: "-1-"), .init(id: "2", token: "-2-A B C"), .init(id: "3", token: "-3-D E F"),
        .init(id: "4", token: "-4-G H I"), .init(id: "5", token: "-5-J K L"), .init(id: "6", token: "-6-M N O"),
        .init(id: "7", token: "-7-P Q R S"), .init(id: "8", token: "-8-T U V"), .init(id: "9", token: "-9-W X Y Z"),
        .init(id: "*", token: "-*-"), .init(id: "0", token: "-0-+"), .init(id: "#", token: "-#-"),
    ]

    private static let fm = FileManager.default
    private static let appContainers = "/private/var/mobile/Containers/Data/Application"

    private static var backupDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Samae/DialerBackups", isDirectory: true)
    }

    // MARK: - Locating the cache

    /// Finds the MobilePhone data container's TelephonyUI cache by scanning the
    /// app-container folder for the one that holds the dialer key images.
    static func locateCache(log: (String) -> Void = { _ in }) throws -> URL {
        try? SamaeAccessCore.grant(appContainers)
        let root = URL(fileURLWithPath: appContainers, isDirectory: true)
        let children = (try? fm.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        for child in children {
            guard (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { continue }
            try? SamaeAccessCore.grant(child.path)
            for name in ["TelephonyUI-10", "TelephonyUI-9", "TelephonyUI-8"] {
                let cache = child.appendingPathComponent("Library/Caches").appendingPathComponent(name)
                var isDir = ObjCBool(false)
                if fm.fileExists(atPath: cache.path, isDirectory: &isDir), isDir.boolValue,
                   hasDialerImages(cache) {
                    log("found dialer cache: \(child.lastPathComponent)/\(name)")
                    return cache
                }
            }
        }
        // No populated cache found: make sure TelephonyUI-10 at least exists in
        // the Phone app's container, creating it when missing, so the folder is
        // ready for iOS to fill once the dialer is opened.
        if let phone = phoneContainer(in: children) {
            let cache = phone.appendingPathComponent("Library/Caches")
                             .appendingPathComponent("TelephonyUI-10")
            var isDir = ObjCBool(false)
            if !(fm.fileExists(atPath: cache.path, isDirectory: &isDir) && isDir.boolValue) {
                ensureDirectory(cache.path)
                log("created dialer cache: \(phone.lastPathComponent)/TelephonyUI-10")
            }
            return cache
        }
        throw DialerThemeError.containerNotFound
    }

    /// The MobilePhone data container: the one whose container metadata names
    /// com.apple.mobilephone, else any container that already holds a
    /// TelephonyUI-* cache folder.
    private static func phoneContainer(in children: [URL]) -> URL? {
        for child in children where metadataBundleID(child) == "com.apple.mobilephone" {
            return child
        }
        for child in children {
            let caches = child.appendingPathComponent("Library/Caches").path
            if let names = try? fm.contentsOfDirectory(atPath: caches),
               names.contains(where: { $0.hasPrefix("TelephonyUI-") }) {
                return child
            }
        }
        return nil
    }

    /// The app bundle id a container belongs to, from its metadata plist.
    private static func metadataBundleID(_ container: URL) -> String? {
        let meta = container.appendingPathComponent(".com.apple.mobile_container_manager.metadata.plist")
        try? SamaeAccessCore.grant(container.path)
        let data = ((try? SamaeAccessCore.readOptional(meta.path)) ?? nil) ?? (try? Data(contentsOf: meta))
        guard let data,
              let d = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return nil }
        return d["MCMMetadataIdentifier"] as? String
    }

    /// Deletes the whole TelephonyUI-10 cache folder so iOS regenerates the
    /// stock dialer keys on the next render. Returns the removed path.
    @discardableResult
    static func resetCache(log: (String) -> Void = { _ in }) throws -> String {
        try? SamaeAccessCore.grant(appContainers)
        let root = URL(fileURLWithPath: appContainers, isDirectory: true)
        let children = (try? fm.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        guard let phone = phoneContainer(in: children) else { throw DialerThemeError.containerNotFound }
        let cache = phone.appendingPathComponent("Library/Caches").appendingPathComponent("TelephonyUI-10")
        guard fm.fileExists(atPath: cache.path) else { return cache.path }
        try? SamaeAccessCore.grant(cache.path)
        removeTree(cache.path)
        log("removed \(phone.lastPathComponent)/TelephonyUI-10")
        return cache.path
    }

    /// Recursively removes a file or directory via direct unlink/rmdir (the
    /// consumed sandbox extension is process-wide).
    private static func removeTree(_ path: String) {
        var st = stat()
        guard lstat(path, &st) == 0 else { return }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            try? SamaeAccessCore.grant(path)
            for k in (try? fm.contentsOfDirectory(atPath: path)) ?? [] { removeTree(path + "/" + k) }
            if rmdir(path) != 0 { try? fm.removeItem(atPath: path) }
        } else {
            if unlink(path) != 0 { try? SamaeAccessCore.remove(path) }
        }
    }

    /// Creates `path` and any missing ancestors via mkdir, granting each parent
    /// through Terminus first (the sandbox extension is process-wide).
    private static func ensureDirectory(_ path: String) {
        var isDir = ObjCBool(false)
        if fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue { return }
        let parent = (path as NSString).deletingLastPathComponent
        if parent.count > 1, !fm.fileExists(atPath: parent) { ensureDirectory(parent) }
        try? SamaeAccessCore.grant(parent)
        _ = mkdir(path, 0o755)
    }

    private static func pngNames(in cache: URL) -> [String] {
        ((try? fm.contentsOfDirectory(atPath: cache.path)) ?? [])
            .filter { $0.lowercased().hasSuffix(".png") }
    }

    private static func hasDialerImages(_ cache: URL) -> Bool {
        pngNames(in: cache).contains { $0.contains("-mask.png") || $0.contains("-white.png") }
    }

    /// Region/locale prefix used in file names (e.g. "en"), read from the cache.
    private static func regCode(in cache: URL) -> String {
        guard let first = pngNames(in: cache).sorted().first,
              let token = first.split(separator: "-").first else { return "other" }
        return String(token)
    }

    /// All appearance-variant files that belong to one key.
    private static func files(for key: DialerKey, regCode: String, in cache: URL) -> [URL] {
        let prefix = regCode + key.token
        return pngNames(in: cache)
            .filter { $0.hasPrefix(prefix) }
            .map { cache.appendingPathComponent($0) }
    }

    /// The light ("mask") representative file for a key's preview.
    private static func representativeLight(for key: DialerKey, regCode: String, in cache: URL) -> URL? {
        let all = files(for: key, regCode: regCode, in: cache)
        return all.first { $0.lastPathComponent.contains("--mask.") }
            ?? all.first { $0.lastPathComponent.contains("-mask.") }
    }

    /// The dark ("white") representative file for a key's preview.
    private static func representativeDark(for key: DialerKey, regCode: String, in cache: URL) -> URL? {
        let all = files(for: key, regCode: regCode, in: cache)
        return all.first { $0.lastPathComponent.contains("--white.") }
            ?? all.first { $0.lastPathComponent.contains("-white.") }
    }

    // MARK: - Reading current keys

    struct Snapshot {
        let cache: URL
        let regCode: String
        /// Current light ("mask" variant) preview PNG per key id (downsized for the grid).
        let previews: [String: Data]
        /// Current dark ("white" variant) preview PNG per key id.
        let previewsDark: [String: Data]
    }

    static func load(log: (String) -> Void = { _ in }) throws -> Snapshot {
        let cache = try locateCache(log: log)
        let code = regCode(in: cache)
        func thumb(_ url: URL?) -> Data? {
            guard let url, let data = try? Data(contentsOf: url) else { return nil }
            if let image = UIImage(data: data), let small = Skins.thumbnail(fromImage: image, maxDimension: 160) {
                return small
            }
            return data
        }
        var previews: [String: Data] = [:]
        var previewsDark: [String: Data] = [:]
        for key in keys {
            if let d = thumb(representativeLight(for: key, regCode: code, in: cache)) { previews[key.id] = d }
            if let d = thumb(representativeDark(for: key, regCode: code, in: cache)) { previewsDark[key.id] = d }
        }
        guard !previews.isEmpty || !previewsDark.isEmpty else { throw DialerThemeError.cacheEmpty }
        return Snapshot(cache: cache, regCode: code, previews: previews, previewsDark: previewsDark)
    }

    // MARK: - Applying

    static var hasBackup: Bool {
        (try? fm.contentsOfDirectory(atPath: backupDir.path).isEmpty == false) ?? false
    }

    /// Writes each chosen image onto every appearance variant of its key. The
    /// image is resized to the existing file's pixel size so the dialpad layout
    /// is preserved. Originals are backed up before the first overwrite.
    @discardableResult
    /// Backward-compatible: one image set applied to every appearance variant.
    static func apply(images: [String: Data], zoom: CGFloat = 1, log: (String) -> Void = { _ in }) throws -> Int {
        try apply(light: images, dark: [:], zoom: zoom, log: log)
    }

    /// Writes the light image onto each key's light ("mask") variants and the dark
    /// image onto its dark ("white") variants, so the themed dialer adapts to the
    /// system appearance. A key with no dark image reuses its light image (the
    /// previous single-layer behaviour). Originals are backed up before the first
    /// overwrite.
    static func apply(light: [String: Data], dark: [String: Data] = [:],
                      zoom: CGFloat = 1, log: (String) -> Void = { _ in }) throws -> Int {
        guard !light.isEmpty || !dark.isEmpty else { return 0 }
        let cache = try locateCache(log: log)
        let code = regCode(in: cache)
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)

        // Back up every variant of each key we are about to touch.
        for key in keys where light[key.id] != nil || dark[key.id] != nil {
            for target in files(for: key, regCode: code, in: cache) {
                try backupIfNeeded(target, log: log)
            }
        }
        var written = 0
        func write(_ raw: Data?, to targets: [URL]) throws {
            guard let raw, let picked = UIImage(data: raw) else { return }
            for target in targets {
                let size = pixelSize(of: target) ?? CGSize(width: 100, height: 100)
                let data = Skins.png(from: picked, size: size, zoom: zoom) ?? raw
                try SamaeAccessCore.writeCreating(target.path, data)
                written += 1
            }
        }
        for key in keys {
            let lightRaw = light[key.id]
            let darkRaw = dark[key.id] ?? lightRaw        // fall back to the light art
            guard lightRaw != nil || darkRaw != nil else { continue }
            let all = files(for: key, regCode: code, in: cache)
            let darkTargets = all.filter { $0.lastPathComponent.contains("-white.") }
            // Everything that is not a dark ("white") variant takes the light art:
            // the light "mask" variants plus any bold or un-suffixed/default glyphs.
            // With no dark image supplied, darkRaw == lightRaw, so every variant gets
            // the same image — identical to the previous single-layer behaviour.
            let lightTargets = all.filter { !$0.lastPathComponent.contains("-white.") }
            try write(lightRaw, to: lightTargets)
            try write(darkRaw, to: darkTargets)
            log("themed key \(key.id)")
        }
        guard written > 0 else { throw DialerThemeError.cacheEmpty }
        return written
    }

    private static func pixelSize(of url: URL) -> CGSize? {
        guard let data = try? Data(contentsOf: url), let image = UIImage(data: data) else { return nil }
        let scale = image.scale
        return CGSize(width: image.size.width * scale, height: image.size.height * scale)
    }

    private static func backupIfNeeded(_ file: URL, log: (String) -> Void) throws {
        let dest = backupDir.appendingPathComponent(file.lastPathComponent)
        if fm.fileExists(atPath: dest.path) {
            guard let size = try fm.attributesOfItem(atPath: dest.path)[.size] as? NSNumber, size.intValue > 0 else {
                throw DialerThemeError.io(L("The existing dialer backup is empty."))
            }
            return
        }
        let data = try Data(contentsOf: file)
        guard !data.isEmpty else { throw DialerThemeError.io(L("The original dialer image is empty.")) }
        try data.write(to: dest, options: .atomic)
        log("backed up \(file.lastPathComponent)")
    }

    /// Restores every backed-up original key image.
    static func restore(log: (String) -> Void = { _ in }) throws {
        let cache = try locateCache(log: log)
        let backups = (try? fm.contentsOfDirectory(at: backupDir, includingPropertiesForKeys: nil,
                                                    options: [.skipsHiddenFiles])) ?? []
        guard !backups.isEmpty else { throw DialerThemeError.io(L("No dialer backup is available.")) }
        for src in backups {
            guard let data = try? Data(contentsOf: src) else { continue }
            let target = cache.appendingPathComponent(src.lastPathComponent)
            try SamaeAccessCore.writeCreating(target.path, data)
            log("restored \(src.lastPathComponent)")
        }
    }
}

/// Local, reusable dialer artwork. System backups remain separate from this library.
struct DialerThemeLibrary {
    struct Item: Codable, Identifiable {
        let id: UUID
        let name: String
    }

    struct Design: Codable {
        let images: [String: Data]
        var imagesDark: [String: Data]? = nil
        let zoom: Double
    }

    private struct Record: Codable {
        let item: Item
        let design: Design
    }

    private let directory: URL

    init(directory: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("DialerThemes", isDirectory: true)) {
        self.directory = directory
    }

    private func url(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString).appendingPathExtension("plist")
    }

    private func validate(_ design: Design) throws {
        let keys = Set(DialerThemeStore.keys.map(\.id))
        func ok(_ dict: [String: Data]) -> Bool {
            Set(dict.keys).isSubset(of: keys)
                && dict.values.reduce(0, { $0 + $1.count }) <= 24 * 1_048_576
                && dict.values.allSatisfy { !$0.isEmpty && $0.count <= 2 * 1_048_576 && ThemeImages.image($0) != nil }
        }
        let dark = design.imagesDark ?? [:]
        guard (!design.images.isEmpty || !dark.isEmpty),
              (0.1...10).contains(design.zoom),
              ok(design.images), ok(dark)
        else { throw DesignError.saved }
    }

    func save(_ design: Design, name: String) throws -> Item {
        let item = Item(id: UUID(), name: String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48)))
        guard !item.name.isEmpty else { throw DesignError.name }
        try validate(design)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try PropertyListEncoder().encode(Record(item: item, design: design))
        guard data.count <= 32 * 1_048_576 else { throw DesignError.size }
        try data.write(to: url(item.id), options: .atomic)
        return item
    }

    private func record(_ id: UUID) throws -> Record {
        let bytes = try ThemeImages.read(url(id), limit: 32 * 1_048_576)
        let record = try PropertyListDecoder().decode(Record.self, from: bytes)
        guard record.item.id == id else { throw DesignError.saved }
        try validate(record.design)
        return record
    }

    func list() throws -> [Item] {
        guard FileManager.default.fileExists(atPath: directory.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .compactMap { file -> Item? in
                guard file.pathExtension == "plist",
                      let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent) else { return nil }
                return try? record(id).item
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func load(_ item: Item) throws -> Design { try record(item.id).design }

    func delete(_ item: Item) throws { try FileManager.default.removeItem(at: url(item.id)) }
}
