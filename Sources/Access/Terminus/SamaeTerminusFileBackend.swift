// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeTerminusFileBackend.swift
//  Samae
//
//  Whole-file replacement for the Terminus tools. The broad root tokens make
//  ordinary reads and writes work; root-owned files are handed to the app's
//  uid through the APFS ownership helper first. Sealed system-volume files
//  keep Samae's established kernel-mapping writer and therefore cannot grow.

import Foundation
import Darwin

struct ToolOperationResult {
    let ok: Bool
    let message: String
    let stagedURL: URL?

    init(ok: Bool, message: String, stagedURL: URL? = nil) {
        self.ok = ok
        self.message = message
        self.stagedURL = stagedURL
    }
}

final class SamaeTerminusFileBackend {
    static let shared = SamaeTerminusFileBackend()
    private static let grantLock = NSLock()
    private static var grantedPaths = Set<String>()

    private init() {}

    var isSystemWriteAvailable: Bool { SamaeTerminusAccess.isActive }

    func readFile(at path: String) -> Data? {
        guard SamaeTerminusAccess.isActive else { return nil }
        return (try? SamaeAccessCore.readOptional(path)) ?? nil
    }

    func stageOrWrite(data: Data, targetPath: String, label: String) -> ToolOperationResult {
        guard SamaeTerminusAccess.ensureAccess() else {
            let reason = SamaeTerminusAccess.statusText
            return ToolOperationResult(ok: false, message: reason.isEmpty
                                       ? "Terminus is not active." : reason)
        }
        let result = Self.writeDirectly(data, to: targetPath)
        SamaeLog.shared.append("[tools] \(label) → \(targetPath): "
            + (result.ok ? "ok" : "failed") + " (\(result.message))")
        return result
    }

    func stageOrWriteFile(sourceURL: URL, targetPath: String, label: String) -> ToolOperationResult {
        guard let data = try? Data(contentsOf: sourceURL) else {
            return ToolOperationResult(ok: false,
                                       message: "Could not read " + sourceURL.path)
        }
        return stageOrWrite(data: data, targetPath: targetPath, label: label)
    }

    /// Async wrapper used by the font tools. The actual write runs on a
    /// background queue so the UI stays responsive while Terminus works.
    func stageOrWriteAsync(data: Data, targetPath: String, label: String) async -> ToolOperationResult {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: self.stageOrWrite(
                    data: data, targetPath: targetPath, label: label))
            }
        }
    }

    /// Paths on the sealed root volume (read-only mount, SSV).
    static func isSealedSystemPath(_ path: String) -> Bool {
        ["/Applications/", "/System/", "/usr/", "/Library/", "/Developer/"].contains { path.hasPrefix($0) }
    }

    static func owner(of path: String) -> (uid: uid_t, gid: gid_t, mode: mode_t)? {
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return (st.st_uid, st.st_gid, st.st_mode)
    }

    @discardableResult
    static func setOwner(_ path: String, uid: uid_t, gid: gid_t) -> Bool {
        var error: NSString?
        return SamaeTerminusSetFileOwner(path, uid, gid, &error)
    }

    /// Replaces the whole file. Sealed files use Samae's kernel-mapping writer
    /// (same-size or smaller only); a regular data-volume file is written
    /// through the process's Terminus tokens after taking ownership, then the
    /// original ownership is restored when possible.
    static func writeDirectly(_ data: Data, to path: String) -> ToolOperationResult {
        guard !data.isEmpty else {
            return ToolOperationResult(ok: false, message: "\(path): empty payload")
        }
        if isSealedSystemPath(path) {
            return overwriteSealed(data, to: path)
        }
        guard FileManager.default.fileExists(atPath: path) else {
            return createOrWrite(data, to: path)
        }

        var st = stat()
        guard lstat(path, &st) == 0 else {
            return ToolOperationResult(ok: false,
                message: "\(path): stat errno \(errno) (\(String(cString: strerror(errno))))")
        }
        let originalUID = st.st_uid
        let originalGID = st.st_gid
        let originalSize = Int(st.st_size)
        let me = getuid()
        let myGID = getgid()
        grantPathIfNeeded(path)

        // Fast path: tokens already cover a writable file.
        var directResult: ToolOperationResult?
        if access(path, W_OK) == 0 {
            directResult = replaceThroughTokens(data, to: path)
            if directResult?.ok == true {
                return restoreOwner(path, uid: originalUID, gid: originalGID,
                                    changed: false, result: directResult!)
            }
        }

        // Take ownership through the APFS helper, then write with the process's
        // own credential so the file can grow or shrink.
        var ownershipChanged = false
        var ownerError: NSString?
        if SamaeTerminusSetFileOwner(path, me, myGID, &ownerError) {
            ownershipChanged = true
        }
        if ownershipChanged {
            directResult = replaceThroughTokens(data, to: path)
            if directResult?.ok == true {
                return restoreOwner(path, uid: originalUID, gid: originalGID,
                                    changed: true, result: directResult!)
            }
        }

        // Last resort for a file we could not open: the kernel writer works in
        // place and therefore cannot grow the file.
        if data.count <= originalSize {
            var error: NSString?
            if SamaeTerminusOverwriteFile(path, data, &error) {
                let result = ToolOperationResult(ok: true,
                    message: "\(path): \(data.count) bytes verified in place")
                return restoreOwner(path, uid: originalUID, gid: originalGID,
                                    changed: ownershipChanged, result: result)
            }
            let detail = (error as String?) ?? "the kernel file writer refused the data"
            let failure = ToolOperationResult(ok: false, message: "\(path): \(detail)")
            return restoreOwner(path, uid: originalUID, gid: originalGID,
                                changed: ownershipChanged, result: failure)
        }
        let detail = ownershipChanged
            ? (directResult?.message ?? "the ownership change did not make the file writable")
            : ((ownerError as String?) ?? "the file is not writable by this app")
        let failure = ToolOperationResult(ok: false,
            message: "\(path): \(detail); the replacement is larger than the original "
                + "\(originalSize) bytes, so it cannot be written in place")
        return restoreOwner(path, uid: originalUID, gid: originalGID,
                            changed: ownershipChanged, result: failure)
    }

    private static func replaceThroughTokens(_ data: Data, to path: String) -> ToolOperationResult {
        let savedFlags = SamaeTerminusFileFlags.clear(path)
        defer {
            if let savedFlags {
                _ = SamaeTerminusFileFlags.restore(path, savedFlags)
            }
        }
        do {
            try SamaeAccessCore.write(path, data)
        } catch {
            return ToolOperationResult(ok: false, message: error.localizedDescription)
        }
        let readBack = (try? SamaeAccessCore.readOptional(path)) ?? nil
        guard let readBack, readBack.count == data.count else {
            let size = readBack?.count ?? -1
            return ToolOperationResult(ok: false,
                message: "\(path): read-back size \(size) does not match \(data.count)")
        }
        if readBack != data {
            return ToolOperationResult(ok: false,
                message: "\(path): the bytes read back differ from the replacement")
        }
        return ToolOperationResult(ok: true,
            message: "\(path): \(data.count) bytes verified on disk")
    }

    /// Requests a sandbox extension for one exact path. The broad root tokens
    /// do not cover another app's bundle on every iOS 27 build.
    private static func grantPathIfNeeded(_ path: String) {
        grantLock.lock()
        let alreadyGranted = grantedPaths.contains(path)
        if !alreadyGranted { grantedPaths.insert(path) }
        grantLock.unlock()
        guard !alreadyGranted else { return }
        var error: NSString?
        if !SamaeTerminusGrantPath(path, &error) {
            grantLock.lock()
            grantedPaths.remove(path)
            grantLock.unlock()
        }
    }

    private static func restoreOwner(_ path: String, uid: uid_t, gid: gid_t,
                                     changed: Bool, result: ToolOperationResult) -> ToolOperationResult {
        guard changed, uid != getuid() || gid != getgid() else { return result }
        var error: NSString?
        if SamaeTerminusSetFileOwner(path, uid, gid, &error) {
            return result
        }
        let detail = (error as String?) ?? "ownership restore failed"
        return ToolOperationResult(ok: false,
            message: result.message + " (original owner was not restored: \(detail))")
    }

    private static func overwriteSealed(_ data: Data, to path: String) -> ToolOperationResult {
        var error: NSString?
        if SamaeTerminusOverwriteFile(path, data, &error) {
            return ToolOperationResult(ok: true,
                message: "\(path): \(data.count) bytes verified via the kernel mapping")
        }
        let detail = (error as String?) ?? "the kernel file writer refused the data"
        return ToolOperationResult(ok: false, message: "\(path): \(detail)")
    }

    /// Writes a preference/plist, creating it when needed. Existing files use
    /// the whole-file replacement above; new files prefer an atomic sibling
    /// write so a daemon never sees a half-written plist.
    static func createOrWrite(_ data: Data, to path: String) -> ToolOperationResult {
        guard !data.isEmpty else {
            return ToolOperationResult(ok: false, message: "\(path): empty payload")
        }
        let existed = FileManager.default.fileExists(atPath: path)
        var originalMode: mode_t = 0o644
        var originalOwner: (uid: uid_t, gid: gid_t)?
        if existed {
            var st = stat()
            if stat(path, &st) == 0 {
                originalMode = st.st_mode & 0o777
                originalOwner = (st.st_uid, st.st_gid)
            }
        }
        let tmp = path + ".samae-tmp"
        _ = unlink(tmp)
        let tfd = open(tmp, O_WRONLY | O_CREAT | O_TRUNC, originalMode)
        if tfd >= 0 {
            _ = fchmod(tfd, originalMode)
            let wrote = writeAll(tfd, data)
            fsync(tfd)
            close(tfd)
            if wrote && rename(tmp, path) == 0 {
                if let owner = originalOwner,
                   owner.uid != getuid() || owner.gid != getgid() {
                    _ = setOwner(path, uid: owner.uid, gid: owner.gid)
                }
                return ToolOperationResult(ok: true,
                    message: "\(path): \(data.count) bytes written atomically")
            }
            _ = unlink(tmp)
        }
        if existed {
            return writeDirectly(data, to: path)
        }
        let fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        guard fd >= 0 else {
            return ToolOperationResult(ok: false,
                message: "\(path): create errno \(errno) (\(String(cString: strerror(errno))))")
        }
        let wrote = writeAll(fd, data)
        fsync(fd)
        close(fd)
        if !wrote {
            return ToolOperationResult(ok: false,
                message: "\(path): write errno \(errno) (\(String(cString: strerror(errno))))")
        }
        return ToolOperationResult(ok: true, message: "\(path): \(data.count) bytes created")
    }

    private static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        var ok = true
        data.withUnsafeBytes { raw in
            var remaining = raw.count
            var base = raw.baseAddress
            while remaining > 0 {
                let written = write(fd, base, remaining)
                if written <= 0 { ok = false; break }
                remaining -= written
                base = base?.advanced(by: written)
            }
        }
        return ok
    }
}
