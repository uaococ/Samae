// SPDX-License-Identifier: GPL-3.0-only
//
//  HomeLayoutStore.swift
//  Reads, backs up, sorts and writes SpringBoard's IconState.plist (and
//  DesiredIconState.plist, which SpringBoard treats as the source of truth on
//  iOS 27) through Samae's own Terminus file access. Only the page order changes;
//  the dock, folder contents, ignored list and widgets are preserved. A backup
//  of the current layout is kept before the first Apply so it can be restored.
//
import Foundation
import Darwin

enum HomeLayoutError: LocalizedError {
    case io(String)
    var errorDescription: String? {
        switch self {
        case .io(let s): return L("Read/write failed: ") + s
        }
    }
}

final class HomeLayoutStore {
    static let shared = HomeLayoutStore()

    struct SlotInfo: Sendable {
        let name: String
        let isFolder: Bool
        let count: Int
        let bundleID: String?
        let iconPath: String?
    }

    struct Preview: Sendable {
        let pages: [[SlotInfo]]
        let dock: [SlotInfo]
    }

    private let fm = FileManager.default
    private let libraryRoot = "/private/var/mobile/Library"
    private let iconStatePath = "/private/var/mobile/Library/SpringBoard/IconState.plist"
    private let desiredIconStatePath = "/private/var/mobile/Library/SpringBoard/DesiredIconState.plist"
    private let lock = NSLock()

    private var layout: [String: Any] = [:]
    private var names: [String: String] = [:]

    private var backupsDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Samae/LayoutBackups")
    }
    private var backupURL: URL { backupsDir.appendingPathComponent("IconState.plist") }
    private var desiredBackupURL: URL { backupsDir.appendingPathComponent("DesiredIconState.plist") }

    // MARK: - Read

    /// Reads IconState.plist and the installed-app name map into the cache.
    func load() throws {
        try SamaeAccessCore.grant(libraryRoot)
        guard let data = fm.contents(atPath: iconStatePath),
              let obj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = obj as? [String: Any] else {
            throw HomeLayoutError.io("IconState.plist could not be read")
        }
        var nameMap = AppCatalog.nameByBundleID()
        for (wid, wc) in WebClipIndex.index() where !wc.title.isEmpty && nameMap[wid] == nil {
            nameMap[wid] = wc.title
        }
        lock.lock()
        layout = dict
        names = nameMap
        lock.unlock()
    }

    // MARK: - Preview

    /// A page-by-page preview of what `mode` would produce, from the cache.
    func preview(mode: IconLayout.SortMode) -> Preview {
        lock.lock(); let base = layout; let nameMap = names; lock.unlock()
        let sorted = IconLayout.sorted(base, mode: mode, names: nameMap)
        func slots(_ raw: Any?) -> [SlotInfo] {
            ((raw as? [Any]) ?? []).map { slot in
                if IconLayout.slotIsFolder(slot), let folder = slot as? [String: Any] {
                    let inner = (folder["iconLists"] as? [Any]) ?? []
                    let count = inner.reduce(0) { $0 + (($1 as? [Any])?.count ?? 0) }
                    return SlotInfo(name: IconLayout.slotName(slot, names: nameMap), isFolder: true, count: count, bundleID: nil, iconPath: nil)
                }
                let sid = slot as? String
                return SlotInfo(name: IconLayout.slotName(slot, names: nameMap), isFolder: false, count: 0,
                                bundleID: sid, iconPath: sid.flatMap { WebClipIndex.iconPath(for: $0) })
            }
        }
        let pages = (sorted["iconLists"] as? [Any] ?? []).map { slots($0) }
        return Preview(pages: pages, dock: slots(sorted["buttonBar"]))
    }

    // MARK: - Backup / restore

    func hasBackup() -> Bool { fm.fileExists(atPath: backupURL.path) }

    /// Snapshots the current on-disk IconState.plist (and DesiredIconState.plist,
    /// when present) to the backup slot.
    func backupCurrent() throws {
        try SamaeAccessCore.grant(libraryRoot)
        guard let data = fm.contents(atPath: iconStatePath) else {
            throw HomeLayoutError.io("IconState.plist could not be read")
        }
        try fm.createDirectory(at: backupsDir, withIntermediateDirectories: true)
        try data.write(to: backupURL, options: .atomic)
        if let desired = fm.contents(atPath: desiredIconStatePath) {
            try desired.write(to: desiredBackupURL, options: .atomic)
        }
    }

    func restoreBackup() throws {
        try SamaeAccessCore.grant(libraryRoot)
        guard let data = fm.contents(atPath: backupURL.path) else {
            throw HomeLayoutError.io(L("No layout backup to restore."))
        }
        guard (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) != nil else {
            throw HomeLayoutError.io("backup is not a valid plist")
        }
        try writeRawFile(iconStatePath, data: data)
        if let desired = fm.contents(atPath: desiredBackupURL.path) {
            try writeRawFile(desiredIconStatePath, data: desired)
        }
        try load()
    }

    // MARK: - Apply

    /// Sorts the cached layout per `mode`, backs up the current state the first
    /// time, writes the result to IconState.plist (and DesiredIconState.plist
    /// when it exists), and updates the cache.
    func applySorted(mode: IconLayout.SortMode) throws {
        try SamaeAccessCore.grant(libraryRoot)
        if !hasBackup() { try backupCurrent() }
        lock.lock(); let base = layout; let nameMap = names; lock.unlock()
        let sorted = IconLayout.sorted(base, mode: mode, names: nameMap)
        let data = try PropertyListSerialization.data(fromPropertyList: sorted, format: .binary, options: 0)
        try writeRawFile(iconStatePath, data: data)
        if fm.fileExists(atPath: desiredIconStatePath) {
            try writeRawFile(desiredIconStatePath, data: data)
        }
        lock.lock(); layout = sorted; lock.unlock()
    }

    // MARK: - Raw write

    private func writeRawFile(_ path: String, data: Data) throws {
        let fd = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
        guard fd >= 0 else {
            throw HomeLayoutError.io("\((path as NSString).lastPathComponent): \(String(cString: strerror(errno)))")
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
            throw HomeLayoutError.io("write \((path as NSString).lastPathComponent): \(String(cString: strerror(errno)))")
        }
    }
}
