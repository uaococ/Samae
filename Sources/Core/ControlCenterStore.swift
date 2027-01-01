// SPDX-License-Identifier: GPL-3.0-only

import Foundation

enum ControlCenterPreferences {
    static let visibilityGroup = "Module Visibility"
    static let groups: Set<String> = ["Control Center", "Control Center Debug", visibilityGroup]
    static let domains: Set<PlistDomain> = [.globalPreferences, .videoConferenceModule, .audioConferenceModule, .pingMyWatchModule]

    static let visibilityTweaks = [
        visibility("CCVideoConferenceVisibility", .videoConferenceModule, "Video Effects", "Overrides visibility for the Video Effects module."),
        visibility("CCAudioConferenceVisibility", .audioConferenceModule, "Mic Mode", "Overrides visibility for the Mic Mode module."),
        visibility("CCPingMyWatchVisibility", .pingMyWatchModule, "Ping My Watch", "Overrides visibility for the Ping My Watch module."),
    ]

    private static func visibility(_ id: String, _ domain: PlistDomain, _ title: String, _ detail: String) -> SBTweak {
        SBTweak(key: id, prefKey: "SBIconVisibility", domain: domain, group: visibilityGroup,
                titleKey: title, detailKey: detail, explicitTriState: true)
    }
}

enum ControlCenterPreset: String, CaseIterable, Identifiable {
    case essentials, media, utilities

    var id: Self { self }

    var title: String {
        switch self {
        case .essentials: return L("Essentials")
        case .media: return L("Media First")
        case .utilities: return L("Utilities First")
        }
    }

    var symbol: String {
        switch self {
        case .essentials: return "slider.horizontal.3"
        case .media: return "play.rectangle"
        case .utilities: return "flashlight.on.fill"
        }
    }

    func ordered(_ controls: [ControlCenterControl]) -> [ControlCenterControl] {
        let preferred: [String]
        switch self {
        case .essentials:
            preferred = ["connectivity", "displaymodule", "controlcenter.audio", "nowplaying", "flashlight", "lowpower"]
        case .media:
            preferred = ["nowplaying", "controlcenter.audio", "airplay", "shazam", "screencapture", "connectivity"]
        case .utilities:
            preferred = ["flashlight", "timer", "calculator", "camera", "qrcode", "lowpower", "orientationlock"]
        }
        func priority(_ control: ControlCenterControl) -> Int {
            preferred.firstIndex { control.kind.lowercased().contains($0) } ?? preferred.count
        }
        return controls.enumerated().sorted {
            let left = priority($0.element)
            let right = priority($1.element)
            return left == right ? $0.offset < $1.offset : left < right
        }.map(\.element)
    }
}

struct ControlCenterControl: Identifiable, Sendable {
    let id: String
    let kind: String
    let size: String

    var title: String { Self.label(for: kind).0 }
    var symbol: String { Self.label(for: kind).1 }

    var footprint: (width: Int, height: Int) {
        switch size.lowercased() {
        case "smalltall": return (1, 2)
        case "smallwide": return (2, 1)
        case "medium": return (2, 2)
        case "mediumwide": return (4, 2)
        case "large": return (4, 4)
        default: return (1, 1)
        }
    }

    static func label(for kind: String) -> (String, String) {
        let lookup: [(String, String, String)] = [
            ("connectivity", "Connectivity", "wifi"),
            ("nowplaying", "Now Playing", "play.fill"),
            ("displaymodule", "Brightness", "sun.max.fill"),
            ("controlcenter.audio", "Volume", "speaker.wave.2.fill"),
            ("orientationlock", "Orientation Lock", "lock.rotation"),
            ("mute", "Silent Mode", "bell.slash.fill"),
            ("flashlight", "Flashlight", "flashlight.on.fill"),
            ("shazam", "Music Recognition", "waveform"),
            ("shortcut", "Shortcut", "square.stack"),
            ("lowpower", "Low Power Mode", "battery.25percent"),
            ("screencapture", "Screen Recording", "record.circle"),
            ("timer", "Timer", "timer"),
            ("calculator", "Calculator", "calculator"),
            ("camera", "Camera", "camera.fill"),
            ("airplay", "Screen Mirroring", "rectangle.on.rectangle"),
            ("qrcode", "Code Scanner", "qrcode.viewfinder"),
            ("pingmywatch", "Ping My Watch", "applewatch.radiowaves.left.and.right"),
            ("focus", "Focus", "moon.fill"),
            ("videoconference", "Video Effects", "video.fill"),
            ("audioconference", "Mic Mode", "mic.fill"),
        ]
        let identifier = kind.lowercased()
        if let entry = lookup.first(where: { identifier.contains($0.0) }) { return (L(entry.1), entry.2) }
        let tail = kind.split(separator: ".").last.map(String.init) ?? kind
        let name = tail.replacingOccurrences(of: "Module$", with: "", options: .regularExpression)
            .replacingOccurrences(of: "([a-z0-9])([A-Z])", with: "$1 $2", options: .regularExpression)
        return (name.isEmpty ? L("Control") : name, "square.grid.2x2")
    }
}

struct ControlCenterPage: Identifiable, Sendable {
    let id: String
    let columns: Int
    var controls: [ControlCenterControl]
}

struct ControlCenterLegacyModule: Identifiable, Sendable {
    let id: String
    var enabled: Bool
}

private enum ControlCenterStoreError: LocalizedError {
    case missing(String), invalid(String), changed, verification, recoveryFailed

    var errorDescription: String? {
        switch self {
        case .missing(let name): return String(format: L("Couldn’t read %@."), name)
        case .invalid(let name): return String(format: L("Unsupported format in %@."), name)
        case .changed: return L("Control Center changed since you opened it. Reload before applying your changes.")
        case .verification: return L("Control Center couldn’t verify the saved changes. The prior file was restored.")
        case .recoveryFailed: return L("The write failed and the prior file couldn’t be restored. Use Restore Backup to recover.")
        }
    }
}

actor ControlCenterStore {
    static let shared = ControlCenterStore()

    enum File: String, Sendable {
        case layout = "ControlsIconState.plist"
        case modules = "ModuleConfiguration.plist"
    }

    struct Snapshot<Value: Sendable>: Sendable {
        let value: Value
        let baseline: Data
        let hasBackup: Bool
    }

    func layout() throws -> Snapshot<[ControlCenterPage]> {
        try read(.layout) { root in
            try Self.pages(in: root)
        }
    }

    func modules() throws -> Snapshot<[ControlCenterLegacyModule]> {
        try read(.modules, parse: Self.modules(in:))
    }

    func applyLayout(_ pages: [ControlCenterPage], baseline: Data) throws -> Snapshot<[ControlCenterPage]> {
        let updated = try Self.reorderedLayout(baseline, orders: pages.map { $0.controls.map(\.id) })
        try commit(updated, baseline: baseline, file: .layout)
        return try layout()
    }

    func applyModules(_ modules: [ControlCenterLegacyModule], baseline: Data) throws -> Snapshot<[ControlCenterLegacyModule]> {
        var format = PropertyListSerialization.PropertyListFormat.xml
        var root = try Self.dictionary(baseline, format: &format, file: .modules)
        let previous = try Self.modules(in: root)
        guard previous.map(\.id) == modules.map(\.id) else { throw ControlCenterStoreError.invalid(File.modules.rawValue) }
        let disabledIDs = Set(modules.lazy.filter { !$0.enabled }.map(\.id))
        let existing = (root["disabled-module-identifiers"] as? [String] ?? []).filter { disabledIDs.contains($0) }
        let existingIDs = Set(existing)
        root["disabled-module-identifiers"] = existing + modules.map(\.id).filter {
            disabledIDs.contains($0) && !existingIDs.contains($0)
        }
        let ordered = root["module-identifiers"] as? [String] ?? []
        let fixed = root["userenabled-fixed-module-identifiers"] as? [String] ?? []
        let listed = Set(ordered + fixed)
        root["module-identifiers"] = ordered + modules.filter { $0.enabled && !listed.contains($0.id) }.map(\.id)
        let updated = try PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0)
        try commit(updated, baseline: baseline, file: .modules)
        return try self.modules()
    }

    func restore(_ file: File) throws {
        let backup = try Data(contentsOf: backupURL(file))
        var format = PropertyListSerialization.PropertyListFormat.xml
        let root = try Self.dictionary(backup, format: &format, file: file)
        switch file {
        case .layout: _ = try Self.pages(in: root)
        case .modules: _ = try Self.modules(in: root)
        }
        let current = try data(file)
        try writeVerified(backup, replacing: current, file: file)
    }

    func hasBackup(_ file: File) -> Bool {
        FileManager.default.fileExists(atPath: backupURL(file).path)
    }

    private func read<Value: Sendable>(_ file: File, parse: ([String: Any]) throws -> Value) throws -> Snapshot<Value> {
        let source = try data(file)
        var format = PropertyListSerialization.PropertyListFormat.xml
        let root = try Self.dictionary(source, format: &format, file: file)
        return Snapshot(value: try parse(root), baseline: source,
                        hasBackup: hasBackup(file))
    }

    private func path(_ file: File) -> String {
        "/private/var/mobile/Library/ControlCenter/" + file.rawValue
    }

    private func backupURL(_ file: File) -> URL {
        URL.documentsDirectory.appendingPathComponent("Samae/ControlCenterBackups", isDirectory: true)
            .appendingPathComponent(file.rawValue)
    }

    private func data(_ file: File) throws -> Data {
        let path = path(file)
        if let data = try? Data(contentsOf: URL(fileURLWithPath: path)) { return data }
        try SamaeAccessCore.grant("/private/var/mobile/Library/ControlCenter")
        guard let data = try SamaeAccessCore.readOptional(path) else { throw ControlCenterStoreError.missing(file.rawValue) }
        return data
    }

    private func commit(_ updated: Data, baseline: Data, file: File) throws {
        guard try data(file) == baseline else { throw ControlCenterStoreError.changed }
        let backup = backupURL(file)
        if !FileManager.default.fileExists(atPath: backup.path) {
            try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
            try baseline.write(to: backup, options: .atomic)
        }
        try writeVerified(updated, replacing: baseline, file: file)
    }

    private func writeVerified(_ updated: Data, replacing previous: Data, file: File) throws {
        guard updated != previous else { return }
        let path = path(file)
        try? SamaeAccessCore.grant("/private/var/mobile/Library/ControlCenter")
        guard try data(file) == previous else { throw ControlCenterStoreError.changed }
        do {
            try SamaeAccessCore.write(path, updated)
            guard try data(file) == updated else { throw ControlCenterStoreError.verification }
        } catch {
            if (try? data(file)) != previous {
                do {
                    try SamaeAccessCore.write(path, previous)
                    guard try data(file) == previous else { throw ControlCenterStoreError.recoveryFailed }
                } catch {
                    throw ControlCenterStoreError.recoveryFailed
                }
            }
            throw error
        }
    }

    nonisolated static func reorderedLayout(_ source: Data, orders: [[String]]) throws -> Data {
        var format = PropertyListSerialization.PropertyListFormat.xml
        var root = try dictionary(source, format: &format, file: .layout)
        let pages = try pages(in: root)
        guard let lists = root["iconLists"] as? [[[String: Any]]], orders.count == pages.count else {
            throw ControlCenterStoreError.invalid(File.layout.rawValue)
        }
        var metadata = root["listMetadata"] as? [String: Any] ?? [:]
        root["iconLists"] = try pages.indices.map { index in
            let previous = pages[index].controls.map(\.id)
            let order = orders[index]
            guard order.count == previous.count, Set(order) == Set(previous) else {
                throw ControlCenterStoreError.invalid(File.layout.rawValue)
            }
            guard previous != order else { return lists[index] }
            var positions = metadata[pages[index].id] as? [String: Any] ?? [:]
            positions["rotatedOrder"] = order
            // Old pins refer to positions before the reordering.
            positions["fixedLocations"] = [String: Int]()
            positions["rotatedFixedLocations"] = [String: Int]()
            metadata[pages[index].id] = positions
            let slots = Dictionary(uniqueKeysWithValues: zip(previous, lists[index]))
            return order.compactMap { slots[$0] }
        }
        root["listMetadata"] = metadata
        return try PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0)
    }

    private nonisolated static func dictionary(_ data: Data, format: inout PropertyListSerialization.PropertyListFormat,
                                               file: File) throws -> [String: Any] {
        guard let root = try PropertyListSerialization.propertyList(from: data, options: [], format: &format) as? [String: Any] else {
            throw ControlCenterStoreError.invalid(file.rawValue)
        }
        return root
    }

    nonisolated static func pages(in root: [String: Any]) throws -> [ControlCenterPage] {
        guard let lists = root["iconLists"] as? [[[String: Any]]],
              let ids = root["listUniqueIdentifiers"] as? [String],
              ids.count == lists.count, Set(ids).count == ids.count,
              root["listMetadata"] == nil || root["listMetadata"] is [String: Any] else {
            throw ControlCenterStoreError.invalid(File.layout.rawValue)
        }
        let metadata = root["listMetadata"] as? [String: Any] ?? [:]
        return try zip(ids, lists).map { pageID, slots in
            let pageMetadata = metadata[pageID] as? [String: Any]
            let columns = min(8, max(2, pageMetadata?["fixedLocationsGridColumns"] as? Int ?? 4))
            var seen = Set<String>()
            let controls = try slots.map { slot in
                guard let id = slot["displayIdentifier"] as? String, !id.isEmpty, seen.insert(id).inserted else {
                    throw ControlCenterStoreError.invalid(File.layout.rawValue)
                }
                let element = (slot["elements"] as? [[String: Any]])?.first
                let kind = element?["moduleIdentifier"] as? String ?? element?["controlKind"] as? String
                    ?? element?["containerBundleIdentifier"] as? String ?? ""
                return ControlCenterControl(id: id, kind: kind, size: slot["gridSize"] as? String ?? "small")
            }
            return ControlCenterPage(id: pageID, columns: columns, controls: controls)
        }
    }

    private nonisolated static func modules(in root: [String: Any]) throws -> [ControlCenterLegacyModule] {
        guard let enabled = root["module-identifiers"] as? [String],
              let disabled = root["disabled-module-identifiers"] as? [String],
              let fixed = root["userenabled-fixed-module-identifiers"] as? [String] else {
            throw ControlCenterStoreError.invalid(File.modules.rawValue)
        }
        let hidden = Set(disabled)
        var seen = Set<String>()
        return (enabled + fixed + disabled).filter { seen.insert($0).inserted }
            .map { ControlCenterLegacyModule(id: $0, enabled: !hidden.contains($0)) }
    }
}
