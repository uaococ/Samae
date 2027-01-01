// SPDX-License-Identifier: GPL-3.0-only
//
//  ToneStore.swift
//  Silence the call-recording disclosure tones, with backup / restore / lock.
//
//  New silence matches the device's own tone: its container, sample rate,
//  channel count and duration. The approach follows Regitela by ichitaso
//  (GPL-3.0), with AirBeep by LinkPass888 and AirliftSilence by YiHoooong for
//  the call-tone idea. The disclosure tones live in
//  /private/var/mobile/Library/CallServices/Greetings/default, reached through
//  the same Terminus Library route as the Wallet card files.
//

import Foundation

enum ToneStoreError: LocalizedError {
    case lease(String)
    case io(String)
    case missingBackup
    case locked

    var errorDescription: String? {
        switch self {
        case .lease(let s): return L("Could not obtain access: ") + s
        case .io(let s): return L("Read/write failed: ") + s
        case .missingBackup: return L("No original tone backup is available.")
        case .locked: return L("The tone files are locked. Unlock them first.")
        }
    }
}

struct ToneFileSpec {
    let name: String
    let systemPath: String
    let ext: String
    let optional: Bool
}

final class ToneStore {
    static let shared = ToneStore()

    private let fm = FileManager.default
    var accessMethod: String { SamaeAccessCore.accessRouteDescription }

    let files: [ToneFileSpec] = [
        ToneFileSpec(name: "StartDisclosureWithTone.m4a",
                     systemPath: "/private/var/mobile/Library/CallServices/Greetings/default/StartDisclosureWithTone.m4a",
                     ext: "m4a", optional: false),
        ToneFileSpec(name: "StartDisclosure.caf",
                     systemPath: "/private/var/mobile/Library/CallServices/Greetings/default/StartDisclosure.caf",
                     ext: "caf", optional: true),
        ToneFileSpec(name: "StopDisclosure.caf",
                     systemPath: "/private/var/mobile/Library/CallServices/Greetings/default/StopDisclosure.caf",
                     ext: "caf", optional: false),
    ]

    private var backupDir: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Samae/ToneBackups", isDirectory: true)
    }

    // MARK: - State

    var hasBackup: Bool {
        files.contains { !$0.optional && fm.fileExists(atPath: backupDir.appendingPathComponent($0.name).path) }
    }

    private func isSilent(_ data: Data, _ spec: ToneFileSpec) -> Bool {
        SamaeCallToneDataIsSilent(data, spec.ext)
    }

    private func matchingSilence(for data: Data, spec: ToneFileSpec) throws -> Data {
        var error: NSError?
        guard let silent = SamaeCallToneSilenceMatching(data, spec.ext, &error),
              !silent.isEmpty else {
            throw ToneStoreError.io(
                (error?.localizedDescription ?? L("Could not generate matching silence."))
                + " (" + spec.name + ")")
        }
        return silent
    }

    /// Safely reads a tone file, returning `nil` if absent or replaced with a directory by another tool.
    private func readToneFile(_ path: String) throws -> Data? {
        do {
            return try SamaeAccessCore.readOptional(path)
        } catch {
            let ns = error as NSError
            if ns.domain == NSPOSIXErrorDomain && ns.code == Int(EISDIR) {
                return nil
            }
            if error.localizedDescription.contains("Is a directory") || error.localizedDescription.contains("errno 21") {
                return nil
            }
            throw error
        }
    }

    /// True when every present, readable tone decodes to silence.
    func isSilenced() -> Bool {
        var sawOne = false
        for spec in files {
            let current = try? readToneFile(spec.systemPath)
            guard let bytes = current ?? nil else {
                if spec.optional { continue }
                return false
            }
            sawOne = true
            if !isSilent(bytes, spec) { return false }
        }
        return sawOne
    }

    func isLocked() -> Bool {
        for spec in files {
            if SamaeAccessCore.isLocked(spec.systemPath) == true { return true }
        }
        return false
    }

    // MARK: - Operations

    private func backupIfNeeded(_ log: (String) -> Void) throws {
        try fm.createDirectory(at: backupDir, withIntermediateDirectories: true)
        for spec in files {
            let dest = backupDir.appendingPathComponent(spec.name)
            if fm.fileExists(atPath: dest.path) { continue }
            guard let data = try readToneFile(spec.systemPath) else {
                continue // absent (optional tone or not shipped)
            }
            if isSilent(data, spec) {
                log("\(spec.name) is already silent; not saving it as the original")
                continue
            }
            try data.write(to: dest, options: .atomic)
            log("backed up \(spec.name)")
        }
    }

    func silence(log: (String) -> Void) throws {
        SamaeLog.shared.append("[tones] silence requested")
        if isLocked() { throw ToneStoreError.locked }
        try backupIfNeeded(log)
        var sawOne = false
        for spec in files {
            let currentData: Data?
            do {
                currentData = try readToneFile(spec.systemPath)
            } catch {
                throw ToneStoreError.io(spec.name + ": " + error.localizedDescription)
            }
            guard let current = currentData else {
                if spec.optional { continue }
                throw ToneStoreError.io(spec.name + " " + L("is missing"))
            }
            sawOne = true
            if isSilent(current, spec) {
                log("\(spec.name) is already silent")
                continue
            }
            let silent = try matchingSilence(for: current, spec: spec)
            try SamaeAccessCore.write(spec.systemPath, silent)
            let writtenData: Data?
            do {
                writtenData = try readToneFile(spec.systemPath)
            } catch {
                try? SamaeAccessCore.write(spec.systemPath, current)
                throw ToneStoreError.io(spec.name + ": " + error.localizedDescription)
            }
            guard let written = writtenData, written == silent else {
                throw ToneStoreError.io(L("verification failed: ") + spec.name)
            }
            guard isSilent(written, spec) else {
                // Never leave a non-silent or half-understood file behind.
                try? SamaeAccessCore.write(spec.systemPath, current)
                throw ToneStoreError.io(L("the generated silence did not verify: ") + spec.name)
            }
            log("silenced \(spec.name)")
        }
        if !sawOne {
            throw ToneStoreError.io(L("No modifiable disclosure tone files were found."))
        }
    }

    func restore(log: (String) -> Void) throws {
        SamaeLog.shared.append("[tones] restore requested")
        if isLocked() { throw ToneStoreError.locked }
        // Only a tone that is still silent is ours to replace. A newer original
        // installed by an iOS update is left alone.
        var originals: [(ToneFileSpec, Data, Data)] = []
        var missing: [String] = []
        var newerOriginals = 0
        var sawOne = false
        for spec in files {
            let currentData: Data?
            do {
                currentData = try readToneFile(spec.systemPath)
            } catch {
                throw ToneStoreError.io(spec.name + ": " + error.localizedDescription)
            }
            guard let current = currentData else {
                if !spec.optional { missing.append(spec.name) }
                continue
            }
            sawOne = true
            if !isSilent(current, spec) {
                newerOriginals += 1
                log("\(spec.name) is not silent (probably a newer original); left unchanged")
                continue
            }
            let src = backupDir.appendingPathComponent(spec.name)
            guard let data = try StoredFile.readIfPresent(src), !data.isEmpty else {
                missing.append(spec.name)
                continue
            }
            if isSilent(data, spec) {
                log("the backup for \(spec.name) is itself silent; refusing to restore it")
                missing.append(spec.name)
                continue
            }
            originals.append((spec, current, data))
        }
        if originals.isEmpty {
            if !missing.isEmpty {
                throw ToneStoreError.io(missing.joined(separator: ", ") + " " + L("is missing"))
            }
            guard sawOne || newerOriginals > 0 else { throw ToneStoreError.missingBackup }
            log("no silenced tone needed restoring")
            return
        }
        for (spec, current, data) in originals {
            try SamaeAccessCore.write(spec.systemPath, data)
            let writtenData: Data?
            do {
                writtenData = try readToneFile(spec.systemPath)
            } catch {
                try? SamaeAccessCore.write(spec.systemPath, current)
                throw ToneStoreError.io(spec.name + ": " + error.localizedDescription)
            }
            guard let written = writtenData, written == data else {
                try? SamaeAccessCore.write(spec.systemPath, current)
                throw ToneStoreError.io(L("verification failed: ") + spec.name)
            }
            log("restored \(spec.name)")
        }
        // Older versions may have saved only some originals. Keep those recoverable.
        if !missing.isEmpty {
            throw ToneStoreError.io(missing.joined(separator: ", ") + " " + L("is missing"))
        }
    }

    func setLocked(_ locked: Bool, log: (String) -> Void) throws {
        for spec in files {
            let present = ((try? readToneFile(spec.systemPath)) ?? nil) != nil
            guard present else { continue }
            try SamaeAccessCore.setLocked(spec.systemPath, locked)
            log("\(locked ? "locked" : "unlocked") \(spec.name)")
        }
    }

    func diagnostics() -> String {
        var lines: [String] = ["signing: " + SamaeAccessCore.signingSummary()]
        lines.append("terminus: " + (SamaeTerminusAccess.isActive ? "active" : "inactive"))
        for spec in files {
            let present = ((try? readToneFile(spec.systemPath)) ?? nil) != nil
            lines.append("\(spec.name): present=\(present)")
        }
        lines.append("silenced=\(isSilenced()) locked=\(isLocked()) backup=\(hasBackup)")
        return lines.joined(separator: "\n")
    }
}

@MainActor
final class ToneModel: ObservableObject {
    @Published var silenced: Bool?
    @Published var locked: Bool?
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var log: [String] = []
    @Published var alertMessage: String?

    var accessMethod: String { ToneStore.shared.accessMethod }
    var hasBackup: Bool { ToneStore.shared.hasBackup }

    func refresh() async {
        guard !busy else { return }
        let store = ToneStore.shared
        let snap: (Bool, Bool) = await Task.detached { (store.isSilenced(), store.isLocked()) }.value
        silenced = snap.0
        locked = snap.1
    }

    private func run(_ title: String, _ body: @escaping (@escaping (String) -> Void) throws -> Void,
                     success: String) async {
        guard !busy else { return }
        busy = true; busyTitle = title; log = []
        let collector = LineCollector(tag: "tones")
        let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do { try body { collector.add($0) }; return .success(()) }
            catch { collector.add("❌ \(error.localizedDescription)"); return .failure(error) }
        }.value
        busy = false
        log = collector.snapshot
        switch result {
        case .success: alertMessage = success
        case .failure(let error): alertMessage = L("Failed: ") + error.localizedDescription
        }
        await refresh()
    }

    func silence() async {
        await run(L("Silencing tones…"),
                  { log in try ToneStore.shared.silence(log: log) },
                  success: L("The recording tones are now silent."))
    }

    func restore() async {
        await run(L("Restoring tones…"),
                  { log in try ToneStore.shared.restore(log: log) },
                  success: L("The original recording tones were restored."))
    }

    func setLocked(_ value: Bool) async {
        await run(value ? L("Locking files…") : L("Unlocking files…"),
                  { log in try ToneStore.shared.setLocked(value, log: log) },
                  success: value ? L("Tone files locked.") : L("Tone files unlocked."))
    }
}
