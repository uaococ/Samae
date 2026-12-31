// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeProcessViewerModel.swift
//  Samae
//
//  Userspace process telemetry model. It never reads kernel memory.

import SwiftUI
import Darwin

enum SamaeProcessSort: String, CaseIterable, Identifiable {
    case cpu = "CPU"
    case memory = "Memory"
    case threads = "Threads"
    case pid = "PID"
    case name = "Name"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .cpu: return L("CPU")
        case .memory: return L("Memory")
        case .threads: return L("Threads")
        case .pid: return L("PID")
        case .name: return L("Name")
        }
    }
}

enum SamaeProcessKind: String {
    case system, app, other

    var label: String {
        switch self {
        case .system: return L("System")
        case .app: return L("Apps")
        case .other: return L("Other")
        }
    }

    var symbol: String {
        switch self {
        case .system: return "gearshape.2.fill"
        case .app: return "app.fill"
        case .other: return "terminal.fill"
        }
    }

    var tint: Color {
        switch self {
        case .system: return .teal
        case .app: return .indigo
        case .other: return .secondary
        }
    }

    static func kind(of process: SamaeTerminusProcessInfo) -> SamaeProcessKind {
        if let path = process.executablePath {
            if path.hasPrefix("/private/var/containers/Bundle/Application/") ||
               path.hasPrefix("/var/containers/Bundle/Application/") ||
               path.hasPrefix("/private/var/mobile/Containers/") ||
               path.hasPrefix("/Applications/") {
                return .app
            }
            if path.hasPrefix("/System/") || path.hasPrefix("/usr/") ||
               path.hasPrefix("/bin/") || path.hasPrefix("/sbin/") ||
               path.hasPrefix("/private/preboot/") {
                return .system
            }
        }
        return process.uid == 0 ? .system : .other
    }
}

enum SamaeProcessScope: String, CaseIterable, Identifiable {
    case all, system, apps, other

    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: return L("All")
        case .system: return L("System")
        case .apps: return L("Apps")
        case .other: return L("Other")
        }
    }
    var kind: SamaeProcessKind? {
        switch self {
        case .all: return nil
        case .system: return .system
        case .apps: return .app
        case .other: return .other
        }
    }
}

private struct SamaeProcessCPUBaseline {
    let usedTicks: UInt64
    let snapshotTicks: UInt64
}

struct SamaeProcessRow: Identifiable {
    let info: SamaeTerminusProcessInfo
    let cpu: Double?
    var id: UInt64 { info.uniquePID }
}

@MainActor
final class SamaeProcessViewerModel: ObservableObject {
    @Published var processes: [SamaeTerminusProcessInfo] = []
    @Published var cpuByProcess: [NSNumber: NSNumber] = [:]
    @Published var captureDate: Date?
    @Published var capturing = false
    @Published var errorMessage: String?
    @Published var query = ""
    @Published var sort: SamaeProcessSort = .cpu
    @Published var autoRefreshSeconds = 0
    @Published var usedMemory: UInt64 = 0
    @Published var systemCPU: Double?
    @Published var scope: SamaeProcessScope = .all

    private var cpuBaseline: [NSNumber: SamaeProcessCPUBaseline] = [:]
    private let usageSampler = SamaeTerminusSystemUsageSampler()
    private let usageQueue = DispatchQueue(label: "com.samae.process-viewer.usage", qos: .utility)
    private var autoTask: Task<Void, Never>?
    private var usageTask: Task<Void, Never>?
    private var visible = false
    private var active = true
    private var firstSnapshot = true
    private var pendingCapture = false

    private static let autoRefreshKey = "SamaeProcessViewerAutoRefreshSeconds"

    init() {
        autoRefreshSeconds = max(0, UserDefaults.standard.integer(forKey: Self.autoRefreshKey))
    }

    var totalThreads: Int {
        processes.reduce(0) { $0 + Int($1.threadCount) }
    }

    var rows: [SamaeProcessRow] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var out: [SamaeProcessRow] = []
        out.reserveCapacity(processes.count)
        for process in processes {
            if let wanted = scope.kind, SamaeProcessKind.kind(of: process) != wanted { continue }
            if !term.isEmpty {
                let path = process.executablePath ?? ""
                let haystack = "\(process.displayName) \(process.pid) \(path)".lowercased()
                if !haystack.contains(term) { continue }
            }
            let cpu = cpuByProcess[NSNumber(value: process.uniquePID)]?.doubleValue
            out.append(SamaeProcessRow(info: process, cpu: cpu))
        }
        switch sort {
        case .cpu:
            out.sort {
                let l = $0.cpu ?? -1, r = $1.cpu ?? -1
                if l != r { return l > r }
                return $0.info.pid < $1.info.pid
            }
        case .memory:
            out.sort {
                if $0.info.footprintBytes != $1.info.footprintBytes {
                    return $0.info.footprintBytes > $1.info.footprintBytes
                }
                return $0.info.pid < $1.info.pid
            }
        case .threads:
            out.sort {
                if $0.info.threadCount != $1.info.threadCount {
                    return $0.info.threadCount > $1.info.threadCount
                }
                return $0.info.pid < $1.info.pid
            }
        case .pid:
            out.sort { $0.info.pid < $1.info.pid }
        case .name:
            out.sort { $0.info.displayName.localizedCaseInsensitiveCompare($1.info.displayName) == .orderedAscending }
        }
        return out
    }

    func setVisible(_ value: Bool) {
        visible = value
        updateTimers()
        if value { capture() }
    }

    func setActive(_ value: Bool) {
        active = value
        updateTimers()
        if value, visible { capture() }
    }

    func setAutoRefresh(_ seconds: Int) {
        autoRefreshSeconds = seconds
        UserDefaults.standard.set(seconds, forKey: Self.autoRefreshKey)
        updateTimers()
    }

    private func updateTimers() {
        let shouldRun = visible && active
        if shouldRun, autoRefreshSeconds > 0 {
            if autoTask == nil {
                autoTask = Task { [weak self] in
                    while !Task.isCancelled {
                        let seconds = await self?.autoRefreshSeconds ?? 0
                        if seconds <= 0 { break }
                        try? await Task.sleep(nanoseconds: UInt64(seconds) * 1_000_000_000)
                        if Task.isCancelled { break }
                        await self?.captureAndWait()
                    }
                }
            }
        } else {
            autoTask?.cancel()
            autoTask = nil
        }
        if shouldRun {
            if usageTask == nil {
                usageTask = Task { [weak self] in
                    while !Task.isCancelled {
                        self?.sampleUsage()
                        try? await Task.sleep(nanoseconds: 1_000_000_000)
                    }
                }
            }
        } else {
            usageTask?.cancel()
            usageTask = nil
        }
    }

    private func sampleUsage() {
        let sampler = usageSampler
        usageQueue.async { [weak self] in
            let usage = sampler.sample()
            let memory = usage.usedMemoryBytes
            let cpu = usage.haveCPU.boolValue ? usage.cpuFraction : nil
            Task { @MainActor [weak self] in
                self?.usedMemory = memory
                self?.systemCPU = cpu
            }
        }
    }

    func capture() {
        if capturing {
            pendingCapture = true
            return
        }
        capturing = true
        Task { [weak self] in
            let outcome = await Self.captureOnce()
            await self?.apply(outcome)
        }
    }

    func captureAndWait() async {
        if capturing {
            pendingCapture = true
            return
        }
        capturing = true
        let outcome = await Self.captureOnce()
        apply(outcome)
    }

    private nonisolated static func captureOnce() async -> (SamaeTerminusProcessTrace?, Error?) {
        await withCheckedContinuation { continuation in
            SamaeTerminusProcessTelemetry.captureSnapshot { trace, error in
                continuation.resume(returning: (trace, error))
            }
        }
    }

    private func apply(_ outcome: (SamaeTerminusProcessTrace?, Error?)) {
        capturing = false
        if let trace = outcome.0 {
            let baseline = cpuBaseline
            var nextBaseline: [NSNumber: SamaeProcessCPUBaseline] = [:]
            nextBaseline.reserveCapacity(trace.processes.count)
            var cpu: [NSNumber: NSNumber] = [:]
            for process in trace.processes {
                let key = NSNumber(value: process.uniquePID)
                let used = process.userTimeTicks &+ process.systemTimeTicks
                if let before = baseline[key], process.snapshotTicks > before.snapshotTicks {
                    let percent = used <= before.usedTicks ? 0.0
                        : 100.0 * Double(used - before.usedTicks) /
                          Double(process.snapshotTicks - before.snapshotTicks)
                    cpu[key] = NSNumber(value: percent)
                }
                nextBaseline[key] = SamaeProcessCPUBaseline(
                    usedTicks: used, snapshotTicks: process.snapshotTicks)
            }
            cpuBaseline = nextBaseline
            cpuByProcess = cpu
            processes = trace.processes
            captureDate = trace.capturedAt
            errorMessage = nil
            if firstSnapshot {
                firstSnapshot = false
                // CPU use is the delta between two snapshots. Take the second
                // one shortly after so the first list is not all dashes.
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    guard let self, self.visible, self.active, !self.capturing else { return }
                    await self.captureAndWait()
                }
            }
        } else {
            errorMessage = outcome.1?.localizedDescription ?? L("The process trace couldn't be captured.")
        }
        if pendingCapture, visible, active {
            pendingCapture = false
            capture()
        }
    }

    func clearError() { errorMessage = nil }
}

// MARK: - Formatting helpers

enum SamaeProcessFormat {
    private static let timebase: mach_timebase_info_data_t = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info
    }()

    static func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .memory)
    }

    static func seconds(ticks: UInt64) -> Double {
        guard timebase.denom != 0 else { return 0 }
        return Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1_000_000_000.0
    }

    static func secondsText(ticks: UInt64) -> String {
        String(format: L("%.3f s"), seconds(ticks: ticks))
    }

    static func date(fromUnix seconds: UInt64) -> String {
        guard seconds > 0 else { return "—" }
        return DateFormatter.localizedString(from: Date(timeIntervalSince1970: TimeInterval(seconds)),
                                              dateStyle: .medium, timeStyle: .medium)
    }

    static func qos(_ value: UInt32) -> String {
        switch value {
        case 1: return L("Maintenance")
        case 2: return L("Background")
        case 3: return L("Utility")
        case 4: return L("Legacy")
        case 5: return L("User Initiated")
        case 6: return L("User Interactive")
        default: return L("Unspecified")
        }
    }

    static func threadState(_ state: UInt32) -> String {
        var parts: [String] = []
        if state & 0x01 != 0 { parts.append(L("Waiting")) }
        if state & 0x02 != 0 { parts.append(L("Suspended")) }
        if state & 0x04 != 0 { parts.append(L("Running")) }
        if state & 0x08 != 0 { parts.append(L("Uninterruptible")) }
        if state & 0x30 != 0 { parts.append(L("Terminating")) }
        if state & 0x80 != 0 { parts.append(L("Idle")) }
        return parts.isEmpty ? L("Unknown") : parts.joined(separator: " · ")
    }

    static func countAndBytes(count: UInt64, bytes bytesValue: UInt64) -> String {
        "\(count) \(L("ops")) · \(bytes(bytesValue))"
    }

    static func metric(_ sample: SamaeTerminusProcessMetricSample) -> String {
        let unit = sample.unit
        if unit == "byte" { return bytes(UInt64(max(sample.value, 0))) }
        if unit == "ns" { return String(format: L("%.3f s"), sample.value / 1_000_000_000.0) }
        let number = NumberFormatter.localizedString(from: NSNumber(value: sample.value), number: .decimal)
        return unit.isEmpty ? number : "\(number) \(unit)"
    }
}
