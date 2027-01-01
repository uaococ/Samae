// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeDaemonStore.swift
//  Samae
//
//  Reads and edits launchd's disabled.plist. Only labels from the vetted
//  catalog can be changed. Saving requires a live Terminus kernel session,
//  re-reads the current list, backs up the original bytes, and replaces the
//  file atomically with XML through SamaeTerminusWriteDaemonPlist.

import SwiftUI
import Darwin

struct SamaeDaemonGroupInfo: Identifiable, Hashable {
    let identifier: String
    let title: String
    let summary: String
    let symbol: String
    let labels: [String]
    let caution: String
    let advanced: Bool
    let legacy: Bool

    var id: String { identifier }
}

@MainActor
final class SamaeDaemonStore: ObservableObject {
    static let path = "/private/var/db/com.apple.xpc.launchd/disabled.plist"
    private static let changedBootKey = "SamaeDaemonChangedBootUUID"

    @Published var groups: [SamaeDaemonGroupInfo] = []
    @Published var disabled: Set<String> = []
    @Published var staged: [String: Bool] = [:]
    @Published var presentLabels: Set<String>? = nil
    @Published var forceEnabled: Set<String> = []
    @Published var loading = false
    @Published var saving = false
    @Published var status = ""
    @Published var alertMessage: String?
    @Published var restartPending = false
    @Published var kernelReady = false
    @Published var directoryRestorePending = false

    private var plist: [String: Any] = [:]
    private var loaded = false

    var hasChanges: Bool { !staged.isEmpty }
    var changeCount: Int { staged.count }
    var isLoaded: Bool { loaded }

    /// The catalog's Software Updates group (the four OTA daemons), whether or
    /// not disabling them is supported on this device. The OTA tool uses this
    /// same group so both screens read and write one shared list.
    var otaGroup: SamaeDaemonGroupInfo? {
        samaeTerminusDaemonCatalog_groups()
            .first { $0.identifier == "ota" }
            .map { Self.info(from: $0, legacy: false) }
    }

    /// False when iOS force-enables one of the OTA daemons, so writing it to
    /// disabled.plist would be ignored by launchd.
    var otaDisableSupported: Bool {
        samaeTerminusDaemonCatalog_ota_disable_supported()
    }

    func load() async {
        guard !loading, !saving else { return }
        loading = true
        kernelReady = SamaeTerminusKernelSessionActive()
        status = L("Reading launchd's list…")
        let outcome = await Task.detached(priority: .userInitiated) {
            Self.readSnapshot()
        }.value
        loading = false
        if let failure = outcome.error {
            alertMessage = failure
            status = L("The daemon list couldn't be read.")
            loaded = false
            return
        }
        alertMessage = nil
        plist = outcome.plist
        updateDisabled()
        presentLabels = outcome.present
        forceEnabled = Set(outcome.forceEnabled)
        rebuildGroups()
        loaded = true
        restartPending = UserDefaults.standard.string(forKey: Self.changedBootKey) == Self.bootUUID()
        status = disabled.isEmpty
            ? L("No daemons are disabled.")
            : String(format: L("%d daemon(s) disabled. These changes apply after a restart."), disabled.count)
        await refreshKernelState()
    }

    /// Called when the screen returns to the foreground: a Terminus session can
    /// be started from Settings while this view is away.
    func refreshKernelState() async {
        let ready = SamaeTerminusKernelSessionActive()
        kernelReady = ready
        directoryRestorePending = SamaeTerminusDaemonDirRestorePending()
        guard directoryRestorePending, ready else { return }
        let message = await Task.detached(priority: .userInitiated) { () -> String? in
            var error: NSString?
            _ = SamaeTerminusRetryPendingDaemonDirRestore(&error)
            return error as String?
        }.value
        directoryRestorePending = SamaeTerminusDaemonDirRestorePending()
        if let message { alertMessage = message }
    }

    func isDisabled(_ label: String) -> Bool { disabled.contains(label) }
    func isEffectivelyDisabled(_ label: String) -> Bool { staged[label] ?? disabled.contains(label) }
    func isPresent(_ label: String) -> Bool { presentLabels?.contains(label) ?? true }
    func isForceEnabled(_ label: String) -> Bool { forceEnabled.contains(label) }

    func canChange(_ label: String, disable: Bool) -> Bool {
        guard samaeTerminusDaemonCatalog_change_is_allowed(label, disable) else { return false }
        if !disable { return true }
        return !isForceEnabled(label) && isPresent(label)
    }

    func groupState(_ group: SamaeDaemonGroupInfo) -> Bool {
        let active = group.labels.filter { canChange($0, disable: true) || isEffectivelyDisabled($0) }
        return !active.isEmpty && active.allSatisfy { isEffectivelyDisabled($0) }
    }

    func groupPartiallyDisabled(_ group: SamaeDaemonGroupInfo) -> Bool {
        let active = group.labels.filter { canChange($0, disable: true) || isEffectivelyDisabled($0) }
        let count = active.filter { isEffectivelyDisabled($0) }.count
        return count > 0 && count < active.count
    }

    func groupMissingCount(_ group: SamaeDaemonGroupInfo) -> Int {
        guard presentLabels != nil else { return 0 }
        return group.labels.filter { !isPresent($0) && !isDisabled($0) }.count
    }

    func groupForceEnabledCount(_ group: SamaeDaemonGroupInfo) -> Int {
        group.labels.filter { isForceEnabled($0) }.count
    }

    func setGroup(_ group: SamaeDaemonGroupInfo, disabled shouldDisable: Bool) {
        for label in group.labels {
            let already = disabled.contains(label)
            if shouldDisable {
                if canChange(label, disable: true) {
                    if already {
                        if staged[label] == false { staged.removeValue(forKey: label) }
                    } else {
                        staged[label] = true
                    }
                }
            } else {
                if already {
                    staged[label] = false
                } else if staged[label] == true {
                    staged.removeValue(forKey: label)
                }
            }
        }
    }

    func setLabel(_ label: String, disabled shouldDisable: Bool) {
        let already = disabled.contains(label)
        if shouldDisable {
            guard canChange(label, disable: true), !already else {
                staged.removeValue(forKey: label)
                return
            }
            staged[label] = true
        } else {
            guard already else {
                staged.removeValue(forKey: label)
                return
            }
            staged[label] = false
        }
    }

    func discard() {
        staged.removeAll()
        status = disabled.isEmpty ? L("No daemons are disabled.") : L("Unsaved changes discarded.")
    }

    var saveSummary: String {
        let off = staged.values.filter { $0 }.count
        let on = staged.count - off
        var parts: [String] = []
        if off > 0 { parts.append(String(format: L("%d daemon(s) will be disabled"), off)) }
        if on > 0 { parts.append(String(format: L("%d daemon(s) will be enabled"), on)) }
        var message = parts.joined(separator: L(", ")) + L(" after the next restart.")
        var cautions: [String] = []
        for group in groups {
            if group.caution.isEmpty { continue }
            if group.labels.contains(where: { staged[$0] == true }) {
                cautions.append("\(group.title): \(group.caution)")
            }
        }
        if !cautions.isEmpty {
            message += "\n\n" + cautions.joined(separator: "\n\n")
        }
        return message
    }

    /// Why the staged changes can't be saved right now, or nil when they can.
    /// Callers that save other things alongside (the OTA tool) check this
    /// first so a daemon failure never leaves a half-applied batch.
    func validateStaged() -> String? {
        guard !staged.isEmpty else { return nil }
        guard loaded else {
            return L("The daemon list couldn't be read.")
        }
        kernelReady = SamaeTerminusKernelSessionActive()
        guard kernelReady else {
            return L("Saving needs an active Terminus kernel session. Open Settings → Access → Test Access, then return here.")
        }
        if directoryRestorePending {
            return L("launchd's folder permissions still need to be restored before the next save. Open Settings → Access → Test Access, then return here.")
        }
        for (label, disable) in staged {
            guard samaeTerminusDaemonCatalog_change_is_allowed(label, disable) else {
                return String(format: L("%@ can't be changed by this catalog."), label)
            }
            if disable, !canChange(label, disable: true) {
                return String(format: L("%@ can't be disabled on this iOS version or is force-enabled by iOS."), label)
            }
        }
        return nil
    }

    @discardableResult
    func save() async -> Bool {
        guard !saving, !staged.isEmpty else { return false }
        if let problem = validateStaged() {
            alertMessage = problem
            return false
        }
        saving = true
        let changes = staged
        let outcome = await Task.detached(priority: .userInitiated) {
            Self.writeSnapshot(changes: changes)
        }.value
        saving = false
        if let failure = outcome.error {
            alertMessage = failure
            return false
        }
        plist = outcome.plist
        updateDisabled()
        rebuildGroups()
        staged.removeAll()
        UserDefaults.standard.set(Self.bootUUID(), forKey: Self.changedBootKey)
        restartPending = true
        directoryRestorePending = SamaeTerminusDaemonDirRestorePending()
        if let warning = outcome.warning {
            alertMessage = warning
        }
        status = L("Saved. Restart the device to apply the daemon changes.")
        return true
    }

    func clearAlert() { alertMessage = nil }

    private func updateDisabled() {
        disabled = Set(plist.compactMap { key, value in
            (value as? NSNumber)?.boolValue == true ? key : nil
        })
    }

    private func rebuildGroups() {
        var found: [SamaeDaemonGroupInfo] = []
        let otaSupported = samaeTerminusDaemonCatalog_ota_disable_supported()
        for group in samaeTerminusDaemonCatalog_groups() {
            if group.identifier == "ota", !otaSupported { continue }
            if let present = presentLabels {
                let anyPresent = group.labels.contains { present.contains($0) }
                let anyDisabled = group.labels.contains { disabled.contains($0) }
                if !anyPresent && !anyDisabled { continue }
            }
            found.append(Self.info(from: group, legacy: false))
        }
        if let legacy = samaeTerminusDaemonCatalog_legacy_recovery_group(plist) {
            found.append(Self.info(from: legacy, legacy: true))
        }
        groups = found
    }

    private nonisolated static func info(from group: SamaeTerminusDaemonGroup, legacy: Bool) -> SamaeDaemonGroupInfo {
        SamaeDaemonGroupInfo(
            identifier: group.identifier,
            title: group.title,
            summary: group.summary,
            symbol: group.symbol,
            labels: group.labels ?? [],
            caution: group.caution ?? "",
            advanced: group.advanced,
            legacy: legacy)
    }

    private nonisolated static func bootUUID() -> String {
        var buffer = [CChar](repeating: 0, count: 64)
        var size = buffer.count - 1
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return "" }
        return String(cString: buffer)
    }

    private struct ReadOutcome {
        var plist: [String: Any]
        var present: Set<String>?
        var forceEnabled: [String]
        var error: String?
    }

    private struct WriteOutcome {
        var plist: [String: Any]
        var warning: String?
        var error: String?
    }

    private nonisolated static func readSnapshot() -> ReadOutcome {
        guard SamaeTerminusAccess.ensureAccess() else {
            return ReadOutcome(plist: [:], present: nil, forceEnabled: [], error:
                SamaeTerminusAccess.statusText.isEmpty ? L("Terminus is not active.") : SamaeTerminusAccess.statusText)
        }
        let read = readPlistData()
        if let error = read.error {
            return ReadOutcome(plist: [:], present: nil, forceEnabled: [], error: error)
        }
        let present = launchdJobLabels()
        let force = samaeTerminusDaemonCatalog_force_enabled_labels() ?? []
        return ReadOutcome(plist: read.plist, present: present, forceEnabled: force, error: nil)
    }

    /// A list that exists but can't be read or parsed is an error, never an
    /// empty dictionary: writing that back would drop every other entry.
    private nonisolated static func readPlistData() -> (plist: [String: Any], data: Data, error: String?) {
        var st = stat()
        let exists = lstat(path, &st) == 0
        if exists, (st.st_mode & S_IFMT) != S_IFREG {
            return ([:], Data(), L("disabled.plist isn't a regular file."))
        }
        var data = Data()
        if exists {
            guard let raw = SamaeTerminusFileBackend.shared.readFile(at: path) else {
                return ([:], Data(), L("disabled.plist exists but couldn't be read. Root file access is required."))
            }
            data = raw
        }
        guard !data.isEmpty else { return ([:], data, nil) }
        guard data.count <= 4 * 1024 * 1024,
              let parsed = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil) as? [String: Any]
        else {
            return ([:], data, L("disabled.plist is too large or isn't a property-list dictionary."))
        }
        return (parsed, data, nil)
    }

    private nonisolated static func launchdJobLabels() -> Set<String>? {
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: "/System/Library/xpc/launchd.plist")),
              let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any]
        else { return nil }
        var labels = Set<String>()
        var queue: [Any] = [root]
        while let node = queue.popLast() {
            guard let dict = node as? [String: Any] else { continue }
            if let label = dict["Label"] as? String { labels.insert(label) }
            for value in dict.values {
                if value is [String: Any] { queue.append(value) }
            }
        }
        return labels.isEmpty ? nil : labels
    }

    private nonisolated static func writeSnapshot(changes: [String: Bool]) -> WriteOutcome {
        guard SamaeTerminusKernelSessionActive() else {
            return WriteOutcome(plist: [:], warning: nil, error:
                "Saving needs an active Terminus kernel session. Open Settings → Access → Test Access first.")
        }
        guard SamaeTerminusAccess.ensureAccess() else {
            return WriteOutcome(plist: [:], warning: nil, error:
                SamaeTerminusAccess.statusText.isEmpty ? "Terminus is not active." : SamaeTerminusAccess.statusText)
        }

        // Re-read at save time so edits made by another tool (or launchd) since
        // this screen loaded are preserved.
        let read = readPlistData()
        if let error = read.error {
            return WriteOutcome(plist: [:], warning: nil, error: error)
        }
        var root = read.plist
        var expected: [String: Any] = [:]
        for (label, disable) in changes {
            guard samaeTerminusDaemonCatalog_change_is_allowed(label, disable) else {
                return WriteOutcome(plist: [:], warning: nil,
                                    error: "\(label) is not an allowed daemon change.")
            }
            if disable {
                root[label] = NSNumber(value: true)
                expected[label] = NSNumber(value: true)
            } else {
                root.removeValue(forKey: label)
                expected[label] = NSNull()
            }
        }

        // Keep the first raw list this build saw. Never overwrite a recovery
        // backup with an already-modified list.
        if !read.data.isEmpty {
            let fm = FileManager.default
            guard let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first else {
                return WriteOutcome(plist: [:], warning: nil,
                                    error: "Samae's Documents folder isn't available, so no backup could be written.")
            }
            let dir = docs.appendingPathComponent("Samae/DaemonBackups", isDirectory: true)
            let backup = dir.appendingPathComponent("disabled.plist")
            if !fm.fileExists(atPath: backup.path) {
                do {
                    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                    try read.data.write(to: backup, options: .atomic)
                } catch {
                    return WriteOutcome(plist: [:], warning: nil,
                                        error: "Couldn't write a safe backup of disabled.plist: \(error.localizedDescription)")
                }
            }
        }

        var warning: NSString?
        var failure: NSString?
        let ok = SamaeTerminusWriteDaemonPlist(root, expected, &warning, &failure)
        if !ok {
            return WriteOutcome(plist: [:], warning: nil,
                                error: (failure as String?) ?? L("The daemon list couldn't be written."))
        }
        return WriteOutcome(plist: root, warning: warning as String?, error: nil)
    }
}
