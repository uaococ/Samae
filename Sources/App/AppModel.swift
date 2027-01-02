// SPDX-License-Identifier: GPL-3.0-only
//
//  AppModel.swift
//

import Foundation
import SwiftUI
import UIKit

struct AccessCheckReport: Identifiable {
    enum Status {
        case works, limited, unavailable

        var emoji: String {
            switch self {
            case .works: return "✅"
            case .limited: return "⚠️"
            case .unavailable: return "❌"
            }
        }

        var label: String {
            switch self {
            case .works: return L("Works")
            case .limited: return L("Limited")
            case .unavailable: return L("Unavailable")
            }
        }
    }

    struct Check: Identifiable {
        let id = UUID()
        let title: String
        let status: Status
        let detail: String
    }

    let id = UUID()
    let checks: [Check]
    let summary: String
}

final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    private let tag: String

    init(tag: String = "samae") { self.tag = tag }

    func add(_ line: String) {
        lock.lock(); lines.append(line); lock.unlock()
        NSLog("[Samae] %@", line)
        SamaeLog.shared.append("[\(tag)] \(line)")
    }

    var snapshot: [String] {
        lock.lock(); defer { lock.unlock() }
        return lines
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var cards: [WalletCard] = []
    @Published var backups: [BackupEntry] = []
    /// Wallet scan outcome for the card-face page: `errorText` is set only
    /// when a scan actually failed, and an empty `cards` means "no cards"
    /// only once `hasScannedCards` is true. Before the first scan the page
    /// shows the scanning state, never "no cards".
    @Published private(set) var hasScannedCards = false
    private var isScanningCards = false
    @Published var errorText: String?
    @Published var alertMessage: String?
    @Published var log: [String] = []
    @Published var busy = false
    @Published var busyTitle = ""
    @Published var diagnostics = ""
    @Published var isRespringing = false
    /// True while Terminus releases its kernel session before the respring starts.
    @Published private(set) var isPreparingRespring = false
    @Published var accessTestResult: AccessCheckReport?
    @Published private(set) var isTestingAccess = false
    @Published var terminusActive = false
    @Published var terminusStatus = ""
    @Published var isStartingTerminus = false
    private var isEstablishingAccess = false
    private var isPreparingFallback = false
    private var isResumingTerminusAfterRespring = false
    private var isWarmingTerminusKernel = false
    private var terminusWarmTask: Task<Bool, Never>?
    private var terminusWarmGeneration = 0
    private var lastTerminusWarmFailure: Date?
    /// Set by the explicit Stop Terminus action. It suppresses automatic
    /// re-warming and the after-respring resume until Run Terminus or a
    /// fresh app process. File-access tokens stay until Samae quits.
    @Published private(set) var isTerminusStopped = false
    @Published private(set) var isStoppingTerminus = false
    private static let terminusWarmFailureCooldown: TimeInterval = 30
    private static let terminusResumeBootKey = "Samae.terminus.resumeBoot"
    /// True once the selected iOS-version route has finished the same full
    /// setup Test Access performs: connect the helper, grant the paths the
    /// system tools use, and open the Terminus backend where applicable.
    @Published private(set) var accessEstablished = false

    /// Gestalt one-key respring: black overlay WebKit page, no popup.
    func confirmRespring(title: String) {
        Alertinator.shared.alert(title: title, body: "确认后将注销当前设备！", actionLabel: "确认注销", action: { [weak self] in self?.respring() })
    }

    func respring() {
        guard !isRespringing, !isPreparingRespring else { return }
        SamaeLog.shared.append("[springboard] respring requested")
        // A warm-up started by the cached-token path can still be bringing the
        // ANE carrier up. Waiting for it to finish means the normal cleanup
        // below sees the resulting session and releases it, instead of the
        // respring racing a fresh acquisition.
        if let warm = terminusWarmTask {
            isPreparingRespring = true
            Task { [weak self] in
                _ = await warm.value
                guard let self else { return }
                self.terminusWarmTask = nil
                self.isWarmingTerminusKernel = false
                self.isPreparingRespring = false
                self.respring()
            }
            return
        }
        SamaeLog.shared.append("[springboard] respring requested (NeoSpring)")
        if SamaeTerminusAccess.isSupported, SamaeTerminusAccess.shouldUseTerminus,
           !SamaeTerminusAccess.requiresManualStart, !isTerminusStopped {
            noteTerminusResumeAfterRespring()
        }
        // A live session owns SpringBoard's target thread. Stop its loops and
        // clean up the live overlays before releasing the kernel for respring.
        SamaeTerminusLiveMode.shared.stop()
        // A respring can end this process before the background cleanup runs.
        // Release the Terminus kernel/socket carrier first, as Terminus does
        // before its own respring; otherwise the kernel can panic in sbflush
        // and reboot the device instead of merely restarting SpringBoard.
        guard SamaeTerminusKernelSessionActive() else {
            isRespringing = true
            return
        }
        isPreparingRespring = true
        Task { [weak self] in
            let released = await Task.detached(priority: .userInitiated) { () -> Bool in
                guard SamaeTerminusKernelSessionActive() else { return false }
                SamaeTerminusReleaseKernelSession()
                return true
            }.value
            guard let self else { return }
            if released {
                SamaeLog.shared.append("[terminus] Kernel session released before respring")
            }
            self.isPreparingRespring = false
            self.isRespringing = true
        }
    }

    // MARK: - Terminus resume after respring

    private static var bootSessionIdentifier: String {
        var buffer = [CChar](repeating: 0, count: 64)
        var size = buffer.count
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return "" }
        return String(cString: buffer)
    }

    /// One background kernel warm-up at a time. File-access tokens can be live
    /// while the ANE/kernel session is not, so this also runs after a launch
    /// that reused cached tokens. The C backend has its own ready fast path.
    private func warmTerminusKernelInBackground() {
        // Opening another tool must not retry a failed ANE chain on every tap.
        // A tool action still asks EnsureBackend directly, and an explicit
        // Test Access / Run Terminus clears this cooldown.
        if let failure = lastTerminusWarmFailure,
           Date().timeIntervalSince(failure) < Self.terminusWarmFailureCooldown { return }
        guard !isRespringing,
              !isPreparingRespring,
              !isWarmingTerminusKernel,
              !isTerminusStopped,
              SamaeTerminusAccess.isSupported,
              SamaeTerminusAccess.isActive,
              !SamaeTerminusAccess.requiresManualStart,
              !SamaeTerminusKernelSessionActive() else { return }
        isWarmingTerminusKernel = true
        terminusWarmGeneration += 1
        let generation = terminusWarmGeneration
        SamaeLog.shared.append("[access] warming Terminus kernel session")
        let warm = Task.detached(priority: .userInitiated) {
            terminus_warm_kernel_backend()
        }
        terminusWarmTask = warm
        Task { [weak self] in
            let warmed = await warm.value
            guard let self else { return }
            // A Stop Terminus action (or a newer warm-up) supersedes this
            // one; that owner has already reset the flags and status.
            guard generation == self.terminusWarmGeneration else { return }
            self.isWarmingTerminusKernel = false
            self.terminusWarmTask = nil
            self.terminusActive = SamaeTerminusAccess.isActive
            self.terminusStatus = SamaeTerminusAccess.statusText
            if warmed {
                self.lastTerminusWarmFailure = nil
                SamaeLog.shared.append("[access] Terminus kernel session ready")
            } else {
                self.lastTerminusWarmFailure = Date()
                SamaeLog.shared.append("[access] Terminus kernel warm-up did not finish")
            }
        }
    }

    /// Release Terminus's kernel/ANE and SpringBoard session right now while
    /// keeping the boot's file-access tokens, so quitting Samae is safe
    /// without waiting for the ten-second background cleanup. A stopped
    /// session is not warmed again and does not resume after a respring;
    /// Run Terminus starts a fresh session.
    func stopTerminus() {
        guard SamaeTerminusAccess.isSupported, !isStoppingTerminus else { return }
        isTerminusStopped = true
        isStoppingTerminus = true
        terminusStatus = L("Stopping Terminus…")
        // A running warm-up belongs to the old session. Invalidate its
        // completion so it cannot put "ready" back after the release, and
        // drop any after-respring resume note from an earlier respring.
        terminusWarmGeneration += 1
        UserDefaults.standard.removeObject(forKey: Self.terminusResumeBootKey)
        SamaeLog.shared.append("[access] stopping the Terminus kernel session")
        Task { [weak self] in
            guard let self else { return }
            if let warm = self.terminusWarmTask {
                _ = await warm.value
            }
            self.terminusWarmTask = nil
            self.isWarmingTerminusKernel = false
            // Stop Live Tweaks and its audio keep-alive while the kernel is
            // still available; the C release below parks the carrier.
            SamaeTerminusLiveMode.shared.stop()
            let released = await Task.detached(priority: .userInitiated) { () -> Bool in
                guard SamaeTerminusKernelSessionActive() else { return false }
                SamaeTerminusReleaseKernelSession()
                return true
            }.value
            self.isStoppingTerminus = false
            self.terminusActive = SamaeTerminusAccess.isActive
            self.terminusStatus = released
                ? L("Terminus stopped. File access stays on until Samae quits.")
                : L("Terminus is already stopped.")
            SamaeLog.shared.append(released
                ? "[access] Terminus kernel session stopped by the user"
                : "[access] Terminus kernel session was already stopped")
        }
    }

    /// A kernel/ANE session cannot be kept alive across a SpringBoard restart:
    /// the socket carrier must be restored first or iOS can panic in sbflush.
    /// The boot-scoped sandbox tokens can survive, so note the respring and
    /// re-consume them plus warm the kernel backend automatically on return.
    private func noteTerminusResumeAfterRespring() {
        let boot = Self.bootSessionIdentifier
        guard !boot.isEmpty else { return }
        let defaults = UserDefaults.standard
        defaults.set(boot, forKey: Self.terminusResumeBootKey)
        defaults.synchronize()
    }

    /// Called when the app becomes active again. It does nothing unless Samae's
    /// own respring path marked this boot for an automatic resume.
    func resumeTerminusAfterRespring() {
        // A session the user stopped stays stopped across a respring.
        if isTerminusStopped {
            UserDefaults.standard.removeObject(forKey: Self.terminusResumeBootKey)
            return
        }
        guard SamaeTerminusAccess.isSupported,
              SamaeTerminusAccess.shouldUseTerminus,
              !SamaeTerminusAccess.requiresManualStart,
              !isResumingTerminusAfterRespring else { return }
        let defaults = UserDefaults.standard
        guard let savedBoot = defaults.string(forKey: Self.terminusResumeBootKey) else { return }
        guard !savedBoot.isEmpty, savedBoot == Self.bootSessionIdentifier else {
            defaults.removeObject(forKey: Self.terminusResumeBootKey)
            return
        }
        defaults.removeObject(forKey: Self.terminusResumeBootKey)
        defaults.synchronize()
        isResumingTerminusAfterRespring = true
        lastTerminusWarmFailure = nil
        SamaeLog.shared.append("[access] respring finished; restoring Terminus automatically")
        Task { [weak self] in
            guard let self else { return }
            let ready = await self.ensureAccessReady()
            if ready { self.warmTerminusKernelInBackground() }
            self.isResumingTerminusAfterRespring = false
            self.terminusActive = SamaeTerminusAccess.isActive
            self.terminusStatus = SamaeTerminusAccess.statusText
            if ready {
                SamaeLog.shared.append("[access] Terminus access restored after respring")
            }
        }
    }

    var cardsRoot: String? { CardStore.shared.cardsRoot }
    var accessMethod: String { CardStore.shared.accessMethod }
    /// Terminus is the only route.
    var isTerminusMode: Bool {
        SamaeTerminusAccess.shouldUseTerminus
    }
    /// Whether Terminus access is actually active. Tools are always
    /// shown; this only drives the enable-Termius prompt inside them.
    var isTerminusUser: Bool {
        isTerminusMode && (terminusActive || SamaeTerminusAccess.isActive)
    }

    var accessReady: Bool {
        SamaeAccessCore.isUnsandboxed || terminusActive
            || SamaeTerminusAccess.isActive || SamaeAccessCore.hasBroadToken
    }
    var accessDetail: String {
        if SamaeAccessCore.isUnsandboxed { return L("Full access — no sandbox") }
        if isTerminusStopped {
            return L("Terminus stopped. File access stays on until Samae quits.")
        }
        if terminusActive || SamaeTerminusAccess.isActive {
            return L("Terminus kernel access")
        }
        if SamaeAccessCore.hasBroadToken { return L("Connected via sandbox token") }
        if isStartingTerminus { return L("Starting Terminus…") }
        if !terminusStatus.isEmpty { return terminusStatus }
        return L("Terminus (iOS 27.0–27.2.1)")
    }

    /// Terminus-only establishment. Never opens Terminus by itself:
    /// forceEstablishAccess only tries it behind the manual gate, so
    /// tools opened before the Settings tap simply report not ready
    /// and prompt to enable Terminus Access.
    @discardableResult
    func ensureAccessReady() async -> Bool {
        // Let an explicit Settings-initiated Terminus attempt finish first.
        while isStartingTerminus || isPreparingFallback {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if accessEstablished {
            warmTerminusKernelInBackground()
            return true
        }
        if isEstablishingAccess {
            while isEstablishingAccess && !accessEstablished {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            return accessEstablished
        }
        isEstablishingAccess = true
        defer { isEstablishingAccess = false }
        let ok = await Task.detached(priority: .userInitiated) {
            AppModel.forceEstablishAccess()
        }.value
        // Reflect the resulting state on the main actor.
        terminusActive = SamaeTerminusAccess.isActive
        if SamaeTerminusAccess.shouldUseTerminus { terminusStatus = SamaeTerminusAccess.statusText }
        if ok { accessEstablished = true }
        if ok && !SamaePersistentBackups.isPersistent {
            // The app-container probe may fail before the access route is
            // ready. Retry once access works, before a tool can create backups.
            _ = await Task.detached(priority: .utility) {
                SamaePersistentBackups.prepare()
            }.value
        }
        if SamaeTerminusAccess.isActive && !SamaeTerminusAccess.requiresManualStart {
            // Load the ANE/kernel backend in the background so the first
            // Terminus tweak does not have to wait for it.
            warmTerminusKernelInBackground()
        }
        return accessEstablished
    }

    /// Opens the current foreground session's access gate from the Settings
    /// button. Saved tokens are consumed here, never during app construction.
    func beginManualAccessSession() {
        SamaeAccessCore.beginManualAccessSession()
        // Re-tapping while access is already live must not flip the
        // Settings row back to disconnected: consumed tokens stay valid
        // for the life of the process.
        if !SamaeTerminusAccess.isActive && !SamaeAccessCore.hasBroadToken {
            accessEstablished = false
        }
        SamaeLog.shared.append("[access] manual access requested from Settings")
    }

    /// Returning from the background keeps the real access state: tokens
    /// consumed earlier stay valid for the life of the process, so an
    /// established session stays connected and usable without another
    /// Settings tap. Only a session that never established access goes
    /// back to waiting for the manual Settings gesture, so nothing can
    /// initialize on its own after a foreground return.
    func requireManualAccess() {
        if accessEstablished || SamaeTerminusAccess.isActive ||
            SamaeAccessCore.hasBroadToken || SamaeAccessCore.isUnsandboxed {
            terminusActive = SamaeTerminusAccess.isActive
            SamaeLog.shared.append("[access] access still active after foreground return")
            return
        }
        SamaeAccessCore.requireManualAccess()
        accessEstablished = false
        SamaeLog.shared.append("[access] waiting for manual Settings access after foreground return")
    }

    nonisolated static func forceEstablishAccess() -> Bool {
        if SamaeAccessCore.isUnsandboxed { return true }
        guard SamaeAccessCore.isManualAccessAuthorized,
              SamaeTerminusAccess.isSupported else {
            return SamaeTerminusAccess.isActive
        }
        return SamaeTerminusAccess.ensureAccess(retry: true, userInitiated: false)
    }

    func bootstrap() async {
        guard cards.isEmpty else { return }
        SamaeAccessCore.installLogger()
        SamaeLog.shared.append("[app] Samae \(Brand.version) (\(Brand.build)) · iOS \(UIDevice.current.systemVersion) · \(DeviceIdentity.displayName)")
        SamaeLog.shared.append("[app] signing: " + SamaeAccessCore.signingSummary())
        SamaeLog.shared.append("[access] automatic startup setup skipped; open Settings and tap Set Up Access")
        await runSelfTestIfNeeded()
        await runSamaeSelfTestIfNeeded()
        if ProcessInfo.processInfo.environment["FACET_RESPRING"] != nil {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            respring()
        }
    }

    /// Starts Terminus after the manual Settings tap.
    func startTerminus(retry: Bool = false, userInitiated: Bool = false) {
        guard SamaeTerminusAccess.isSupported else { return }
        if isStartingTerminus || isStoppingTerminus { return }
        if retry || userInitiated {
            isTerminusStopped = false
            lastTerminusWarmFailure = nil
        }
        if retry { SamaeTerminusAccess.resetUnfinishedAttempts() }
        if SamaeTerminusAccess.isActive && !retry {
            terminusActive = true
            terminusStatus = SamaeTerminusAccess.statusText
            // Cached boot tokens make access active without a live kernel
            // session. Start its warm-up now instead of waiting for the first
            // tool to ask for it.
            warmTerminusKernelInBackground()
            return
        }
        isStartingTerminus = true
        terminusStatus = L("Starting Terminus…")
        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                let ok = SamaeTerminusAccess.ensureAccess(retry: retry,
                                                     userInitiated: userInitiated)
                return (ok, SamaeTerminusAccess.statusText)
            }.value
            guard let self else { return }
            self.isStartingTerminus = false
            self.terminusActive = outcome.0
            self.terminusStatus = outcome.1
            SamaeLog.shared.append("[access] Terminus: \(outcome.1)")
            if outcome.0 {
                self.accessEstablished = true
                self.terminusStatus = outcome.1
                self.warmTerminusKernelInBackground()
                // Same refresh the already-connected Settings tap performs,
                // so the Wallet page is not left with a stale empty list.
                await self.rescan(showSpinner: false)
            } else {
                self.accessEstablished = false
            }
        }
    }

    /// Safe write probe: creates a uniquely named empty temp file in
    /// the directory and deletes it immediately. No existing content
    /// is modified; failure to delete also counts as not writable.
    nonisolated static func writeProbe(directory: String) -> Bool {
        let probe = directory + "/.samae-access-check-\(getpid())"
        let fd = open(probe, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard fd >= 0 else { return false }
        close(fd)
        return unlink(probe) == 0
    }

    /// Terminus only: probed only when already started manually in
    /// Settings (Test Access never enables it).
    func testAccess() {
        guard !isTestingAccess else { return }
        isTestingAccess = true
        accessTestResult = nil
        Task.detached(priority: .userInitiated) {
            func badge(_ ok: Bool) -> String { ok ? "\u{2705}" : "\u{274C}" }
            let terminusBuild = SamaeTerminusAccess.isSupported
            let terminusOK = SamaeTerminusAccess.isActive
            let terminusStatus = terminusOK
                ? SamaeTerminusAccess.statusText
                : L("Not started. Tap Terminus Access in Settings to start it manually.")
            var sections: [String] = []
            var checks: [AccessCheckReport.Check] = []
            func check(_ title: String, _ status: AccessCheckReport.Status, _ detail: String = "") {
                checks.append(.init(title: title, status: status, detail: detail))
            }

            if terminusBuild {
                check(L("Terminus access"), terminusOK ? .works : .unavailable, terminusStatus)
                sections.append("")
                sections.append("\u{1F9E0} " + L("Terminus (iOS 27.0–27.2.1)"))
                sections.append("   " + badge(terminusOK) + " " + L("Kernel read/write and sandbox tokens"))
                if !terminusStatus.isEmpty { sections.append("   " + terminusStatus) }
                let roots = SamaeTerminusAccess.consumedRoots
                if terminusOK && !roots.isEmpty {
                    sections.append("   " + L("Covered roots: ") + roots.joined(separator: ", "))
                }
            }

            // --- App Group ---
            let hasGroup = SamaeAccessCore.hasAppGroup
            let groupID = SamaeAccessCore.appGroupIdentifier ?? "-"
            let groupReadableWritable = SamaeAccessCore.appGroupRoot.map {
                (try? FileManager.default.contentsOfDirectory(atPath: $0)) != nil
                    && Self.writeProbe(directory: $0)
            } ?? false
            check(L("App Groups"), groupReadableWritable ? .works : (hasGroup ? .limited : .unavailable),
                  hasGroup ? groupID : L("No available App Group container."))
            sections.append("")
            sections.append("\u{1F4E6} " + L("App Group"))
            sections.append("   " + badge(groupReadableWritable) + " " + groupID)

            // --- Representative paths, probed route by route ---
            // (Data/Application, Shared/AppGroup, MobileGestalt cache
            // below); /Applications and the system Library need Terminus.
            sections.append("")
            sections.append("\u{1F4C2} " + L("Representative paths"))
            var checkedPaths = 0
            var readableWritablePaths = 0
            // Probe a concrete child, not the root itself: the root
            // directory is not an authorizable target. Candidates are
            // known-stable children; container roots pick the first
            // listable child container.
            func probeTarget(root: String, candidates: [String]) -> String {
                for candidate in candidates where access(candidate, F_OK) == 0 {
                    return candidate
                }
                if let children = try? FileManager.default.contentsOfDirectory(atPath: root) {
                    for child in children.sorted() {
                        let target = root + "/" + child
                        var isDir: ObjCBool = false
                        if FileManager.default.fileExists(atPath: target, isDirectory: &isDir),
                           isDir.boolValue {
                            return target
                        }
                    }
                }
                return candidates.first ?? root
            }
            // /Applications sits on the read-only system volume: no
            // directory inside it can take a write probe, so that row is
            // verified by reading/listing through the consumed Terminus
            // tokens. The /var rows get a real write probe inside the
            // concrete child directory, never at the container root.
            let paths: [(String, String, String, Bool)] = [
                (L("Applications"), "/Applications",
                 probeTarget(root: "/Applications",
                             candidates: ["/Applications/Preferences.app",
                                          "/Applications/MobileSafari.app"]), false),
                (L("System Library"), "/private/var/mobile/Library",
                 probeTarget(root: "/private/var/mobile/Library",
                             candidates: ["/private/var/mobile/Library/Preferences",
                                          "/private/var/mobile/Library/Caches"]), true),
                (L("App Data"), ContainerLookup.dataRoot,
                 probeTarget(root: ContainerLookup.dataRoot, candidates: []), true),
                (L("Shared App Groups"), ContainerLookup.appGroupRoot,
                 probeTarget(root: ContainerLookup.appGroupRoot, candidates: []), true),
            ]
            for (short, path, target, writeProbeRequired) in paths {
                checkedPaths += 1
                var probeErrno: Int32 = 0
                func readableWritable() -> Bool {
                    errno = 0
                    guard access(target, R_OK) == 0 else { probeErrno = errno; return false }
                    guard (try? FileManager.default.contentsOfDirectory(atPath: target)) != nil else {
                        probeErrno = errno; return false
                    }
                    guard writeProbeRequired else { return true }
                    if Self.writeProbe(directory: target) { return true }
                    probeErrno = errno
                    return false
                }
                var route = ""
                var tried: [String] = []
                if terminusOK {
                    tried.append("Terminus")
                    if readableWritable() { route = "Terminus" }
                }
                let ok = !route.isEmpty
                if ok { readableWritablePaths += 1 }
                let detail: String
                if ok {
                    detail = path + " · " + (writeProbeRequired
                        ? String(format: L("Readable and writable via %@"), route)
                        : String(format: L("Readable via %@ (read-only system volume)"), route))
                } else {
                    let reason = probeErrno != 0
                        ? String(cString: strerror(probeErrno))
                        : L("write probe failed")
                    detail = path + " · " + String(
                        format: L("Not readable/writable via %@. Probe %@ failed: %@"),
                        tried.joined(separator: "/"), target, reason)
                }
                check(short, ok ? .works : .unavailable, detail)
                sections.append("   " + badge(ok) + " " + short + "  (" + detail + ")")
            }

            // --- MobileGestalt cache, one route at a time ---
            // Only Terminus has a switch: probed only if already
            // its own. Write is probed with access(W_OK) only; file
            // content is never modified by the test.
            sections.append("")
            sections.append("\u{1F4BE} " + L("MobileGestalt cache"))
            let mgPath = MGURL.fsGestaltURL.path
            func mgReadableWritable() -> Bool {
                access(mgPath, R_OK) == 0 && access(mgPath, W_OK) == 0
                    && (try? Data(contentsOf: MGURL.fsGestaltURL)) != nil
            }
            // Route 1: Terminus — only when its switch is already on.
            var terminusRouteOK = false
            if terminusOK {
                if !mgReadableWritable() && SamaeAccessCore.isManualAccessAuthorized {
                    try? SamaeAccessCore.grant(MGURL.fsGestaltURL.deletingLastPathComponent().path)
                }
                terminusRouteOK = mgReadableWritable()
            }
            let mgRoute = terminusRouteOK ? "Terminus" : ""
            let mgOK = !mgRoute.isEmpty
            let mgDetail = mgOK
                ? mgPath + " · " + String(format: L("Readable and writable via %@"), mgRoute)
                : mgPath + " · " + L("Not readable/writable via Terminus. Tap Terminus Access in Settings to enable it.")
            check(L("MobileGestalt cache"), mgOK ? .works : .unavailable, mgDetail)
            sections.append("   " + badge(mgOK) + " " + mgDetail)

            let text = sections.joined(separator: "\n")
            NSLog("[Samae] access-test\n%@", text)
            SamaeLog.shared.append("[access] " + text)
            let routeSummary = terminusOK
                ? L("Access method: Terminus (iOS 27.0–27.2.1).")
                : L("Terminus not started. Tap Terminus Access in Settings to enable it.")
            let accessSummary: String
            if mgOK && readableWritablePaths == checkedPaths {
                accessSummary = L("Samae could read and write all the system locations it checked, including the MobileGestalt cache.")
            } else if mgOK {
                accessSummary = String(format: L("MobileGestalt cache is readable and writable via %@. Some checked locations are not readable/writable yet."), mgRoute)
            } else if readableWritablePaths > 0 {
                accessSummary = String(format: L("Samae could read and write %d of %d system locations. Some tools may be limited."), readableWritablePaths, checkedPaths)
            } else {
                accessSummary = L("Samae couldn’t read/write the system locations it checked. Tap Terminus Access in Settings, then try again.")
            }
            await MainActor.run {
                self.terminusActive = terminusOK
                self.terminusStatus = terminusOK ? terminusStatus : self.terminusStatus
                self.accessTestResult = AccessCheckReport(checks: checks, summary: [routeSummary, accessSummary].joined(separator: "\n"))
                self.isTestingAccess = false
            }
        }
    }

    /// 命令行自检：-e '{"FACET_SELFTEST":"statusbar"}'。
    /// statusbar / tone / all 打印对应通道诊断。
    private func runSamaeSelfTestIfNeeded() async {
        let env = ProcessInfo.processInfo.environment
        guard let mode = env["FACET_SELFTEST"], !mode.isEmpty else { return }
        NSLog("[Samae] selftest mode=%@", mode)

        if mode == "statusbar" || mode == "all" {
            let diag: String = await Task.detached { StatusBarStore.shared.diagnostics() }.value
            NSLog("[Samae] statusBar diagnostics:\n%@", diag)
            SamaeLog.shared.append("[selftest] statusbar:\n\(diag)")
        }
        if mode == "statuswrite" {
            var cfg = StatusBarConfig()
            cfg.carrierOn = true
            cfg.carrier = "FACET"
            cfg.batteryOn = true
            cfg.battery = 42
            let result: String = await Task.detached(priority: .userInitiated) {
                do {
                    _ = try StatusBarStore.shared.apply(cfg) { NSLog("[Samae] %@", $0) }
                    return "ok"
                } catch {
                    return "failed: \(error.localizedDescription)"
                }
            }.value
            NSLog("[Samae] statuswrite %@", result)
            SamaeLog.shared.append("[selftest] statuswrite \(result)")
        }
        if mode == "statusread" {
            let desc: String = await Task.detached(priority: .userInitiated) {
                let classic = "/private/var/mobile/Library/SpringBoard/statusBarOverrides"
                var parts: [String] = []
                if let data = (try? SamaeAccessCore.readOptional(classic)) ?? nil {
                    parts.append("classic=\(SamaeStatusBarDescribe(data))")
                } else {
                    parts.append("classic=absent")
                }
                if let archive = (try? SamaeAccessCore.readOptional(StatusBarArchive.path)) ?? nil {
                    try? archive.write(to: URL(fileURLWithPath: NSHomeDirectory() + "/Documents/StatusBarOverrides.archive"))
                    let names = StatusBarArchive.carrierNames(from: archive)
                    let utf8 = archive.range(of: Data("FACET".utf8)) != nil
                    let utf16le = archive.range(of: Data([0x46,0x00,0x41,0x00,0x43,0x00,0x45,0x00,0x54,0x00])) != nil
                    let utf16be = archive.range(of: Data([0x00,0x46,0x00,0x41,0x00,0x43,0x00,0x45,0x00,0x54])) != nil
                    let head = archive.prefix(8).map { String(format: "%02x", $0) }.joined()
                    parts.append("archive=\(archive.count)B carrier=\(names?.primary ?? "-")/\(names?.secondary ?? "-") samae=\(utf8 || utf16le || utf16be) head=\(head)")
                } else {
                    parts.append("archive=absent")
                }
                return parts.joined(separator: " | ")
            }.value
            NSLog("[Samae] statusread %@", desc)
            SamaeLog.shared.append("[selftest] statusread \(desc)")
        }
        if mode == "statusrestore" {
            let result: String = await Task.detached(priority: .userInitiated) {
                do {
                    _ = try StatusBarStore.shared.restore { NSLog("[Samae] %@", $0) }
                    let cfg = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("Samae/statusBar-config.json")
                    try? FileManager.default.removeItem(at: cfg)
                    return "restored"
                } catch {
                    return "failed: \(error.localizedDescription)"
                }
            }.value
            NSLog("[Samae] statusrestore %@", result)
            SamaeLog.shared.append("[selftest] statusrestore \(result)")
        }
        if mode == "statusbars" {
            let bars = Int(env["FACET_BARS"] ?? "4") ?? 4
            let result: String = await Task.detached(priority: .userInitiated) {
                guard let data = StatusBarArchive.data(primaryCarrier: "FACET",
                                                       secondaryCarrier: nil,
                                                       primaryBars: bars,
                                                       secondaryBars: nil) else {
                    return "build failed"
                }
                do {
                    try SamaeAccessCore.writeCreating(StatusBarArchive.path, data)
                    let readback = (try? SamaeAccessCore.readOptional(StatusBarArchive.path)) ?? nil
                    return "wrote bars=\(bars) \(data.count)B readback=\(readback?.count ?? 0)B"
                } catch {
                    return "failed: \(error.localizedDescription)"
                }
            }.value
            NSLog("[Samae] statusbars %@", result)
            SamaeLog.shared.append("[selftest] statusbars \(result)")
        }
        if mode == "statuscopy" {
            let result: String = await Task.detached(priority: .userInitiated) {
                let src = URL(fileURLWithPath: NSHomeDirectory() + "/Documents/test.archive")
                guard let data = try? Data(contentsOf: src) else { return "no test.archive" }
                do {
                    try SamaeAccessCore.writeCreating(StatusBarArchive.path, data)
                    let readback = (try? SamaeAccessCore.readOptional(StatusBarArchive.path)) ?? nil
                    return "copied \(data.count)B readback=\(readback?.count ?? 0)B"
                } catch {
                    return "failed: \(error.localizedDescription)"
                }
            }.value
            NSLog("[Samae] statuscopy %@", result)
            SamaeLog.shared.append("[selftest] statuscopy \(result)")
        }
        if mode == "tone" || mode == "all" {
            let diag: String = await Task.detached { ToneStore.shared.diagnostics() }.value
            NSLog("[Samae] tone diagnostics:\n%@", diag)
        }
        if mode == "all" {
            let diag: String = await Task.detached { CardStore.shared.diagnostics() }.value
            NSLog("[Samae] card diagnostics:\n%@", diag)
        }
    }

    /// 命令行自检：-e '{"CARDFACE_SELFTEST":"apply"}' 启动后直接把测试图写进一张卡，
    /// 方便用 devicectl --console 做无人值守验证；"restore" 则还原最近一次备份。
    private func runSelfTestIfNeeded() async {
        let env = ProcessInfo.processInfo.environment
        guard let mode = env["CARDFACE_SELFTEST"], !mode.isEmpty else { return }
        NSLog("[CardFace] selftest mode=%@", mode)
        guard let root = CardStore.shared.cardsRoot else {
            NSLog("[CardFace] selftest: no cards root")
            return
        }
        let wanted = env["CARDFACE_CARD"] ?? ""
        var card = cards.first { !wanted.isEmpty && $0.id.localizedCaseInsensitiveContains(wanted) }
        if card == nil {
            card = cards.first { $0.artworkHash != "-" && !$0.organization.contains("Apple") }
        }
        if card == nil { card = cards.first }
        guard let target = card else {
            NSLog("[CardFace] selftest: no cards")
            return
        }
        let dir = root + "/" + target.id + ".pkpass"
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted()
        NSLog("[CardFace] selftest card=%@ org=%@ files=%@", target.id, target.organization,
              names.joined(separator: ","))

        if mode == "restore" {
            if let backup = backups.first(where: { $0.cardID == target.id }) {
                await restore(backup)
                NSLog("[CardFace] selftest restored %@", backup.id)
            } else {
                NSLog("[CardFace] selftest: no backup for %@", target.id)
            }
            return
        }

        let image = Skins.testImage(label: "SELFTEST \(target.id.prefix(8))")
        guard let png = Skins.png(from: Skins.normalize(image), size: Skins.cardSize) else {
            NSLog("[CardFace] selftest: png failed")
            return
        }
        await apply(pngData: png, to: target)
        NSLog("[CardFace] selftest done alert=%@", alertMessage ?? "-")
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted()
        NSLog("[CardFace] selftest after files=%@", files.joined(separator: ","))
    }

    func rescan(showSpinner: Bool = true) async {
        guard !isScanningCards else { return }
        isScanningCards = true
        defer { isScanningCards = false }
        if showSpinner { busy = true; busyTitle = L("Scanning Wallet…") }
        defer { if showSpinner { busy = false } }
        let store = CardStore.shared
        let result: Result<[WalletCard], Error> = await Task.detached(priority: .userInitiated) {
            do { return .success(try store.scan()) } catch { return .failure(error) }
        }.value
        hasScannedCards = true
        switch result {
        case .success(let cards):
            self.cards = cards
            self.errorText = nil
            SamaeLog.shared.append("[wallet] scan: \(cards.count) cards via \(store.accessMethod)")
        case .failure(let error):
            self.errorText = error.localizedDescription
            SamaeLog.shared.append("[wallet] scan failed: \(error.localizedDescription)")
        }
        backups = await Task.detached { store.backups() }.value
    }

    func apply(pngData: Data, to card: WalletCard) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Writing") + " \(card.displayName)…"
        log = []
        let collector = LineCollector(tag: "wallet")
        let store = CardStore.shared
        let result: Result<CardStore.ApplyResult, Error> = await Task.detached(priority: .userInitiated) {
            do {
                return .success(try store.apply(pngData: pngData, to: card, log: { collector.add($0) }))
            } catch {
                collector.add("❌ \(error.localizedDescription)")
                return .failure(error)
            }
        }.value
        busy = false
        log = collector.snapshot
        switch result {
        case .success(let applied):
            alertMessage = String(format: L("Wrote %d files (sha256 %@…). Force-quit Wallet and reopen it to refresh the artwork."), applied.written, String(applied.artworkHash.prefix(12)))
        case .failure(let error):
            alertMessage = L("Failed: ") + error.localizedDescription
        }
        await rescan(showSpinner: false)
    }

    func applyBulk(_ jobs: [(card: WalletCard, png: Data)], title: String) async {
        guard !busy, !jobs.isEmpty else { return }
        busy = true
        busyTitle = title
        log = []
        let collector = LineCollector(tag: "wallet")
        let store = CardStore.shared
        let results: [String] = await Task.detached(priority: .userInitiated) {
            var lines: [String] = []
            for job in jobs {
                do {
                    let applied = try store.apply(pngData: job.png, to: job.card, log: { collector.add($0) })
                    lines.append("\u{2713} \(job.card.displayName): wrote \(applied.written) files")
                } catch {
                    collector.add("\u{274C} \(job.card.displayName): \(error.localizedDescription)")
                    lines.append("\u{2717} \(job.card.displayName): \(error.localizedDescription)")
                }
            }
            return lines
        }.value
        busy = false
        log = collector.snapshot
        alertMessage = results.joined(separator: "\n")
            + "\n" + L("Force-quit Wallet and reopen it to refresh the artwork.")
        await rescan(showSpinner: false)
    }

    func restore(_ entry: BackupEntry) async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Restoring") + " \(entry.cardName)…"
        log = []
        let collector = LineCollector(tag: "backups")
        let store = CardStore.shared
        let result: Result<Int, Error> = await Task.detached(priority: .userInitiated) {
            do { return .success(try store.restore(backupID: entry.id, log: { collector.add($0) })) }
            catch {
                collector.add("❌ \(error.localizedDescription)")
                return .failure(error)
            }
        }.value
        busy = false
        log = collector.snapshot
        switch result {
        case .success(let count):
            alertMessage = String(format: L("Restored %d files. Force-quit Wallet and reopen it to apply."), count)
        case .failure(let error):
            alertMessage = L("Restore failed: ") + error.localizedDescription
        }
        await rescan(showSpinner: false)
    }

    func deleteBackup(_ entry: BackupEntry) {
        CardStore.shared.deleteBackup(backupID: entry.id)
        backups = CardStore.shared.backups()
    }

    /// The persistent backup links may be created after the first scan (for
    /// example after the access route becomes ready). Refresh the Wallet
    /// backup list without running a full Wallet scan.
    func reloadBackups() {
        backups = CardStore.shared.backups()
    }

    func runDiagnostics() async {
        guard !busy else { return }
        busy = true
        busyTitle = L("Running diagnostics…")
        let text = await Task.detached(priority: .userInitiated) {
            CardStore.shared.diagnostics()
        }.value
        diagnostics = text
        busy = false
    }

}
