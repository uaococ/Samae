// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeAccessCore.swift
//  Terminus-only access core: manual gate, consumed-token roots, export
//  token cache, App Group container and direct file I/O. The former
//  carrier/helper and Terminus routes were removed; every system
//  path now requires Terminus opened manually in Settings.
//

import Foundation
import Darwin

enum SamaeAccessError: LocalizedError {
    case access(String)
    case io(String)
    var errorDescription: String? {
        switch self {
        case .access(let s):
            return L("Could not obtain access: ") + s + "\n\n"
                + L("Open Settings and tap Terminus Access to enable access.")
        case .io(let s): return L("Read/write failed: ") + s
        }
    }
}

enum SamaeAccessCore {
    #if !WIDGET_EXTENSION
    private static let manualAccessLock = NSLock()
    private static var manualAccessAuthorized = false

    /// Access is opened only after the user requests it in Settings for the
    /// current foreground session. A background return closes this gate.
    static var isManualAccessAuthorized: Bool {
        manualAccessLock.lock(); defer { manualAccessLock.unlock() }
        return manualAccessAuthorized
    }

    static func beginManualAccessSession() {
        manualAccessLock.lock()
        manualAccessAuthorized = true
        manualAccessLock.unlock()
    }

    static func requireManualAccess() {
        manualAccessLock.lock()
        manualAccessAuthorized = false
        manualAccessLock.unlock()
    }
    #else
    static var isManualAccessAuthorized: Bool { true }
    static func beginManualAccessSession() {}
    static func requireManualAccess() {}
    #endif

    // The Objective-C transport has one pending XPC reply/error slot. All
    // features share it, so a per-feature lock cannot prevent overlapping calls.
    // Recursive locking keeps grant + create/remove sequences together when
    // they call another wrapper method on the same worker thread.
    private static let tokenLock = NSLock()
    private static var adoptedRoots: Set<String> = []

    /// True when a broad token covers system paths, as opposed to a narrow
    /// MobileGestalt token that only covers its own target. Terminus roots
    /// are adopted as in-process roots and count as broad.
    static var hasBroadToken: Bool {
        tokenLock.lock(); defer { tokenLock.unlock() }
        return adoptedRoots.contains("/") ||
            adoptedRoots.contains("/private/var")
    }

    #if !WIDGET_EXTENSION
    /// Terminus-issued root tokens cached for this boot, as export lines
    /// ("token;path", one per path) for pasting into other tools. Empty
    /// until the user has manually started Terminus in Settings; reading
    /// this never starts it. Tokens die at reboot.
    /// Re-issue the export cache when Terminus is already active but
    /// the cache is missing. Never starts Terminus.
    /// Returns the real failure reason when no tokens can be exported.
    @discardableResult
    static func refreshTerminusTokenCache() -> String? {
        guard SamaeTerminusAccess.isActive else {
            return L("Terminus is not started yet.")
        }
        if terminus_sbx_ensure_token_cache() { return nil }
        return terminus_sbx_token_cache_error()
            ?? L("Export tokens could not be re-issued.")
    }

    static var terminusExportTokens: [(path: String, line: String)] {
        guard SamaeTerminusAccess.isActive else { return [] }
        let tokens = terminus_sbx_export_tokens() ?? [:]
        return ["/", "/private/var"].compactMap { path in
            guard let token = tokens[path], !token.isEmpty else { return nil }
            let line = token.hasSuffix(";" + path) ? token : token + ";" + path
            return (path, line)
        }
    }
    #endif

    private static func normalizePath(_ path: String) -> String {
        var p = path
        while p.count > 1 && p.hasSuffix("/") { p.removeLast() }
        if p.hasPrefix("/var/") { p = "/private" + p }
        return p
    }

    /// True when a consumed token (or an unsandboxed build) already covers the
    /// path, so a direct syscall works without any XPC grant.
    static func hasTokenCoverage(for path: String) -> Bool {
        if isUnsandboxed { return true }
        let target = normalizePath(path)
        // App Group container is always reachable from the app's own sandbox —
        // no XPC grant, no token needed.
        if let ag = appGroupRoot, target == ag || target.hasPrefix(ag + "/") {
            return true
        }
        tokenLock.lock(); let roots = adoptedRoots; tokenLock.unlock()
        for root in roots {
            // A token for "/" is a prefix of every absolute path; comparing
            // root + "/" literally would produce "//" and never match.
            if root == "/" { return true }
            if target == root || target.hasPrefix(root + "/") { return true }
        }
        return false
    }

    #if !WIDGET_EXTENSION
    /// Terminus is the only route. It starts only behind the manual
    /// Settings gate (ensureAccess enforces it); otherwise this throws
    /// the prompt to open Terminus Access.
    private static func ensureTerminus(for path: String, writable: Bool = false) throws {
        guard SamaeTerminusAccess.shouldUseTerminus else { return }
        if hasTokenCoverage(for: path) { return }
        // Local/app-owned files and already-accessible paths never need the
        // kernel route. Missing paths likewise should not start Terminus.
        if access(path, writable ? W_OK : R_OK) == 0 { return }
        if access(path, F_OK) != 0 { return }
        if !SamaeTerminusAccess.isActive {
            _ = SamaeTerminusAccess.ensureAccess()
        }
        if !hasTokenCoverage(for: path) && access(path, writable ? W_OK : R_OK) != 0 {
            let detail = SamaeTerminusAccess.statusText
            throw SamaeAccessError.access(detail.isEmpty ? L("Terminus is not active.") : detail)
        }
    }
    #else
    private static func ensureTerminus(for path: String, writable: Bool = false) throws {}
    #endif

    /// Registers an in-process Terminus token
    /// so the direct-I/O fast path covers `path`. Not persisted: these tokens
    /// die with the process and are re-minted on the next launch.
    static func adoptTokenRoot(_ path: String) {
        let norm = normalizePath(path)
        tokenLock.lock()
        adoptedRoots.insert(norm)
        tokenLock.unlock()
    }

    #if !WIDGET_EXTENSION
    /// SystemGroup containers sit under /private/var but the broad root and
    /// /private/var extensions do not cover them on every iOS 27 build. A
    /// per-path extension is needed for the MobileGestalt cache and the
    /// configuration-profile plists. Keep the request narrow: the extension is
    /// issued only for this subtree and only when ordinary access is refused.
    private static let terminusSystemGroupRoot =
        "/private/var/containers/Shared/SystemGroup"
    private static let terminusPathGrantLock = NSLock()
    private static var terminusPathGrants = Set<String>()

    private static func isTerminusSystemGroupPath(_ path: String) -> Bool {
        let target = normalizePath(path)
        return target == terminusSystemGroupRoot ||
            target.hasPrefix(terminusSystemGroupRoot + "/")
    }

    /// Issues and consumes one Terminus read-write extension for `path` when
    /// the existing broad tokens cannot reach it. Returns true only after the
    /// sandbox accepts a real access check for the requested operation.
    @discardableResult
    private static func grantTerminusSystemGroupPath(_ path: String, writable: Bool) -> Bool {
        guard SamaeTerminusAccess.shouldUseTerminus, SamaeTerminusAccess.isActive,
              isTerminusSystemGroupPath(path) else { return false }
        let target = normalizePath(path)
        let required = writable ? W_OK : R_OK
        if access(target, required) == 0 { return true }
        guard access(target, F_OK) == 0 else { return false }

        terminusPathGrantLock.lock()
        let alreadyGranted = terminusPathGrants.contains(target)
        terminusPathGrantLock.unlock()
        if alreadyGranted { return access(target, required) == 0 }

        var error: NSString?
        let granted = SamaeTerminusGrantPath(target, &error)
        terminusPathGrantLock.lock()
        if granted {
            terminusPathGrants.insert(target)
        }
        terminusPathGrantLock.unlock()
        if granted {
            adoptTokenRoot(target)
            SamaeLog.shared.append("[access] Terminus path grant acquired for " + target)
        } else {
            SamaeLog.shared.append("[access] Terminus path grant failed for " + target
                + ": " + ((error as String?) ?? "unknown error"))
        }
        return granted && access(target, required) == 0
    }
    #endif

    // MARK: - Connection

    /// True when the binary carries the TrollStore no-sandbox entitlement, so
    /// every system path is reachable with a plain syscall and the XPC grant
    /// dance is unnecessary. Probed once against a directory no sandboxed app
    /// can open and no token ever covers, so token order can't fool it.
    static let isUnsandboxed: Bool = {
        let fd = open("/private/var/mobile/Media", O_RDONLY | O_DIRECTORY)
        if fd >= 0 { close(fd); return true }
        return false
    }()

    // MARK: - App Group container (always-reachable sandbox area)

    /// Reads one entitlement from our own code signature. SecTask isn't in the
    /// public iOS SDK headers, so it is resolved dynamically; this keeps the
    /// build working on toolchains without a public Security link.
    private static func selfEntitlementValue(_ name: String) -> Any? {
        guard let sec = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW),
              let createP = dlsym(sec, "SecTaskCreateFromSelf"),
              let copyP = dlsym(sec, "SecTaskCopyValueForEntitlement") else { return nil }
        typealias CreateFn = @convention(c) (UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?
        typealias CopyFn = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?,
                                           UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?
        let create = unsafeBitCast(createP, to: CreateFn.self)
        let copy = unsafeBitCast(copyP, to: CopyFn.self)
        guard let taskRaw = create(nil) else { return nil }
        let task = Unmanaged<AnyObject>.fromOpaque(taskRaw)
        defer { task.release() }
        let key = name as CFString
        let keyPtr = Unmanaged.passUnretained(key).toOpaque()
        guard let valueRaw = copy(taskRaw, keyPtr, nil) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(valueRaw).takeRetainedValue()
    }

    private static func entitles(_ name: String) -> Bool {
        guard let value = selfEntitlementValue(name) else { return false }
        if let number = value as? NSNumber { return number.boolValue }
        return value as? Bool ?? false
    }

    /// App Group IDs declared in our own code signature's
    /// `com.apple.security.application-groups` entitlement.
    private static func entitledAppGroups() -> [String] {
        selfEntitlementValue("com.apple.security.application-groups") as? [String] ?? []
    }

    /// WebClips lives in its own sandbox storage class. A Terminus root token
    /// covers its path but still does not open that class; only a signed
    /// WebClips entitlement, an unsandboxed binary, or the helper service can.
    /// Exposed so Icon Themes can choose a Terminus-native engine instead of
    /// calling the helper when these entitlements were stripped at signing.
    static var hasWebClipsEntitlement: Bool {
        entitles("com.apple.private.WebClips.read-write") ||
            entitles("com.apple.private.security.storage.WebClips")
    }

    /// True when ordinary syscalls can write the WebClips storage class.
    static var canUseWebClipsDirectly: Bool {
        isUnsandboxed || hasWebClipsEntitlement
    }

    /// Human-readable route used by diagnostics.
    static var accessRouteDescription: String {
        if isUnsandboxed { return "direct (no sandbox)" }
        #if !WIDGET_EXTENSION
        if SamaeTerminusAccess.isActive { return "Terminus sandbox" }
        #endif
        if hasBroadToken { return "sandbox token" }
        return "Terminus not active"
    }

    /// Absolute path of the first usable app-group container (nil when no
    /// group is entitled or none has a provisioned container). The container
    /// is a normal sandbox location — any file beneath it is readable and
    /// writable without any sandbox-extension token, so it's an always-safe
    /// staging area for stores like MobileGestaltStore and the
    /// OTA/Screen Time helpers.
    static let appGroupRoot: String? = {
        let fm = FileManager.default
        for g in entitledAppGroups() where !g.isEmpty {
            if let url = fm.containerURL(forSecurityApplicationGroupIdentifier: g) {
                return normalizePath(url.path)
            }
        }
        return nil
    }()

    /// Identifier of the first usable app group, for diagnostics.
    static let appGroupIdentifier: String? = {
        let fm = FileManager.default
        for g in entitledAppGroups() where !g.isEmpty {
            if fm.containerURL(forSecurityApplicationGroupIdentifier: g) != nil { return g }
        }
        return nil
    }()

    /// True when a usable app-group container is reachable. Exposed for UI and
    /// for tools (OTA, MobileGestalt) that prefer the app group.
    static var hasAppGroup: Bool { appGroupRoot != nil }

    /// Build an absolute path under the app's own app-group container. Returns
    /// nil when no app group is entitled or provisioned, so callers can fall
    /// back to another route.
    static func appGroupPath(_ relative: String) -> String? {
        guard let root = appGroupRoot else { return nil }
        if relative.isEmpty { return root }
        let trimmed = relative.hasPrefix("/") ? String(relative.dropFirst()) : relative
        return root + "/" + trimmed
    }

    @discardableResult

    /// Terminus-only grant: succeeds when a consumed Terminus token
    /// covers the path or the path is already writable (own container /
    /// App Group). Otherwise throws the Terminus prompt.
    static func grant(_ path: String) throws {
        try ensureTerminus(for: path, writable: true)
        #if !WIDGET_EXTENSION
        _ = grantTerminusSystemGroupPath(path, writable: true)
        #endif
        if isUnsandboxed || hasTokenCoverage(for: path) { return }
        if access(path, W_OK) == 0 { return }
        throw SamaeAccessError.access(L("Terminus is not active."))
    }

    static func isStorageClassPath(_ path: String) -> Bool {
        let target = normalizePath(path)
        return target == "/private/var/mobile/Library/WebClips"
            || target.hasPrefix("/private/var/mobile/Library/WebClips/")
    }

    static func readOptional(_ path: String) throws -> Data? {
        try ensureTerminus(for: path)
        #if !WIDGET_EXTENSION
        _ = grantTerminusSystemGroupPath(path, writable: false)
        if SamaeTerminusAccess.shouldUseTerminus, !hasTokenCoverage(for: path),
           access(path, R_OK) != 0, access(path, F_OK) != 0 {
            return nil
        }
        let direct = hasTokenCoverage(for: path) ||
            (SamaeTerminusAccess.shouldUseTerminus && access(path, R_OK) == 0)
        #else
        let direct = hasTokenCoverage(for: path)
        #endif
        if direct {
            let fd = open(path, O_RDONLY)
            if fd < 0 {
                if errno == ENOENT { return nil }
                throw SamaeAccessError.io(String(cString: strerror(errno)) + " (open)")
            }
            defer { close(fd) }
            var out = Data()
            var buf = [UInt8](repeating: 0, count: 16384)
            while true {
                let n = Darwin.read(fd, &buf, buf.count)
                if n > 0 { out.append(contentsOf: buf[0..<n]) }
                else if n == 0 { break }
                else { throw SamaeAccessError.io(String(cString: strerror(errno)) + " (read)") }
            }
            return out
        }
        throw SamaeAccessError.access(L("Terminus is not active."))
    }

    /// Writes in place. The file must already exist (open without O_CREAT).
    /// When a consumed token covers the path, writes directly with a syscall.
    static func write(_ path: String, _ data: Data) throws {
        try ensureTerminus(for: path, writable: true)
        #if !WIDGET_EXTENSION
        _ = grantTerminusSystemGroupPath(path, writable: true)
        if SamaeTerminusAccess.shouldUseTerminus, !hasTokenCoverage(for: path),
           access(path, W_OK) != 0, access(path, F_OK) != 0 {
            throw SamaeAccessError.io("No such file or directory (open)")
        }
        let direct = hasTokenCoverage(for: path) ||
            (SamaeTerminusAccess.shouldUseTerminus && access(path, W_OK) == 0)
        #else
        let direct = hasTokenCoverage(for: path)
        #endif
        if direct {
            let fd = open(path, O_WRONLY | O_TRUNC)
            guard fd >= 0 else {
                throw SamaeAccessError.io(String(cString: strerror(errno)) + " (open)")
            }
            defer { close(fd) }
            try writeAll(fd, data)
            return
        }
        throw SamaeAccessError.access(L("Terminus is not active."))
    }

    /// Shared syscall write loop used by the token fast paths.
    private static func writeAll(_ fd: Int32, _ data: Data) throws {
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
        fsync(fd)
        if !ok { throw SamaeAccessError.io(String(cString: strerror(errno)) + " (write)") }
    }

    /// Writes, creating the file if needed: grant the parent directory, then
    /// open with O_CREAT. The consumed sandbox extension is process-wide, so the
    /// Darwin open here sees the same access the shim's own writes do.
    static func writeCreating(_ path: String, _ data: Data) throws {
        let dir = (path as NSString).deletingLastPathComponent
        #if !WIDGET_EXTENSION
        _ = grantTerminusSystemGroupPath(dir, writable: true)
        #endif
        try grant(dir)
        try openWriteCreate(path, data, regrantDir: dir)
    }

    private static func openWriteCreate(_ path: String, _ data: Data, regrantDir dir: String) throws {
        var fd = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
        if fd < 0, errno == EACCES || errno == EPERM {
            try grant(dir)
            fd = open(path, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
        }
        guard fd >= 0 else {
            throw SamaeAccessError.io(String(cString: strerror(errno)) + " (open)")
        }
        defer { close(fd) }
        try writeAll(fd, data)
    }

    /// Removes a file after granting its parent directory.
    static func remove(_ path: String) throws {
        let dir = (path as NSString).deletingLastPathComponent
        try grant(dir)
        if unlink(path) != 0, errno != ENOENT {
            throw SamaeAccessError.io(String(cString: strerror(errno)) + " (unlink)")
        }
    }

    // MARK: - Immutable flag

    static func isLocked(_ path: String) -> Bool? {
        #if !WIDGET_EXTENSION
        do { try ensureTerminus(for: path) } catch { return nil }
        #endif
        var st = stat()
        guard lstat(path, &st) == 0 else { return nil }
        return (st.st_flags & UInt32(UF_IMMUTABLE)) != 0
    }

    static func setLocked(_ path: String, _ locked: Bool) throws {
        try ensureTerminus(for: path, writable: true)
        var st = stat()
        guard lstat(path, &st) == 0 else {
            throw SamaeAccessError.io(String(cString: strerror(errno)) + " (lstat)")
        }
        var flags = st.st_flags
        let immutable = UInt32(UF_IMMUTABLE)
        if locked { flags |= immutable } else { flags &= ~immutable }
        if chflags(path, flags) != 0 {
            throw SamaeAccessError.io(String(cString: strerror(errno)) + " (chflags)")
        }
    }

    // MARK: - Diagnostics / logging

    static func signingSummary() -> String {
        let appID = signingAppIdentifier
        return appID.isEmpty ? "unknown" : appID
    }

    static var signingAppIdentifier: String {
        selfEntitlementValue("application-identifier") as? String ?? ""
    }

    static func bundleMismatch() -> Bool { false }

    static func installLogger() {}
}
