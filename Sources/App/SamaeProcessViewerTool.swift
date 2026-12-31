// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeProcessViewerTool.swift
//  Samae
//
//  Modern userspace Process Viewer and per-process detail screen.

import SwiftUI

struct SamaeProcessViewerTool: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @StateObject private var model = SamaeProcessViewerModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {

            Section {
                HStack(spacing: 18) {
                    stat(title: L("Processes"), value: "\(model.processes.count)")
                    stat(title: L("Threads"), value: "\(model.totalThreads)")
                    stat(title: L("RAM"), value: model.usedMemory == 0 ? "—" : SamaeProcessFormat.bytes(model.usedMemory))
                    stat(title: L("CPU"), value: model.systemCPU.map { String(format: "%.0f%%", $0 * 100) } ?? "—")
                }
                if let date = model.captureDate {
                    Text(String(format: L("Captured %@ · userspace telemetry, no kernel memory access"),
                                DateFormatter.localizedString(from: date, dateStyle: .none, timeStyle: .medium)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else if model.capturing {
                    Text(L("Capturing process trace…"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text(L("No snapshot captured yet. Telemetry reads Apple's MetricMeasurement trace without kernel access."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if let error = model.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                }
            }
            .themedCard()

            Section {
                Picker("", selection: $model.scope) {
                    ForEach(SamaeProcessScope.allCases) { scope in
                        Text(scope.label).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
            }

            let rows = model.rows
            if rows.isEmpty {
                if !model.processes.isEmpty {
                    Section {
                        Text(L("No processes match this filter."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .themedCard()
                } else {
                    Section {
                        if model.capturing {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(L("Capturing process trace…"))
                            }
                        } else {
                            Button {
                                Task { await model.captureAndWait() }
                            } label: {
                                Label(L("Capture Process Snapshot"), systemImage: "camera.metering.center.weighted")
                            }
                        }
                    } footer: {
                        Text(L("The first snapshot has no CPU percentage. Samae takes a second snapshot so the list can show CPU use."))
                    }
                    .themedCard()
                }
            } else {
                Section {
                    ForEach(rows) { row in
                        NavigationLink {
                            SamaeProcessDetailView(process: row.info, cpu: row.cpu)
                        } label: {
                            processRow(row)
                        }
                    }
                } header: {
                    Text(L("Processes"))
                } footer: {
                    Text(L("CPU is the use between the last two snapshots; 100% is one full core. The total at the top covers all cores."))
                }
            }
        }
        .searchable(text: $model.query, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: Text(L("Filter by name, PID or path")))
        .navigationTitle(L("Process Viewer"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    ForEach(SamaeProcessSort.allCases) { sort in
                        Button {
                            model.sort = sort
                        } label: {
                            Label(sort.label, systemImage: model.sort == sort ? "checkmark" : "")
                        }
                    }
                } label: {
                    Label(L("Sort"), systemImage: "arrow.up.arrow.down")
                }
                .accessibilityLabel(L("Sort processes"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        model.setAutoRefresh(0)
                    } label: {
                        Label(L("Off"), systemImage: model.autoRefreshSeconds == 0 ? "checkmark" : "")
                    }
                    ForEach([2, 5, 10], id: \.self) { seconds in
                        Button {
                            model.setAutoRefresh(seconds)
                        } label: {
                            Label("\(seconds)s", systemImage: model.autoRefreshSeconds == seconds ? "checkmark" : "")
                        }
                    }
                } label: {
                    Label(L("Auto-refresh"), systemImage: "timer")
                }
                .accessibilityLabel(L("Auto-refresh"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await model.captureAndWait() }
                } label: {
                    Label(L("Refresh"), systemImage: "arrow.clockwise")
                }
                .disabled(model.capturing)
            }
        }
        .refreshable { await model.captureAndWait() }
        .onAppear { model.setVisible(true) }
        .onDisappear { model.setVisible(false) }
        .onChange(of: scenePhase) { _, phase in
            model.setActive(phase == .active)
        }
    }

    private func stat(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline.monospacedDigit())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func processRow(_ row: SamaeProcessRow) -> some View {
        HStack(spacing: 12) {
            let kind = SamaeProcessKind.kind(of: row.info)
            Image(systemName: kind.symbol)
                .font(.title3)
                .foregroundStyle(kind.tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.info.displayName).foregroundStyle(.primary)
                Text("PID \(row.info.pid) · \(row.info.threadCount) \(L("threads"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(row.cpu.map { String(format: "%.1f%%", $0) } ?? "—")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle((row.cpu ?? 0) >= 5 ? .primary : .secondary)
                if row.info.footprintBytes > 0 {
                    Text(SamaeProcessFormat.bytes(row.info.footprintBytes))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct SamaeProcessDetailView: View {
    let process: SamaeTerminusProcessInfo
    let cpu: Double?
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @State private var metricSections: [SamaeTerminusProcessMetricSection] = []
    @State private var loadingMetrics = false
    @State private var metricError: String?

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    let kind = SamaeProcessKind.kind(of: process)
                    Image(systemName: kind.symbol)
                        .font(.largeTitle)
                        .foregroundStyle(kind.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(process.displayName).font(.headline)
                        Text("PID \(process.pid) · \(process.threadCount) \(L("threads"))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(cpu.map { String(format: "%.1f%%", $0) } ?? "—")
                        .font(.title3.monospacedDigit())
                }
            }
            .themedCard()

            Section {
                LabeledContent(L("Name"), value: process.displayName)
                LabeledContent(L("PID"), value: "\(process.pid)")
                LabeledContent(L("Unique PID"), value: "\(process.uniquePID)")
                if process.parentPID >= 0 {
                    LabeledContent(L("Parent PID"), value: "\(process.parentPID)")
                }
                LabeledContent(L("UID"), value: "\(process.uid)")
                LabeledContent(L("GID"), value: "\(process.gid)")
                if let path = process.executablePath, !path.isEmpty {
                    LabeledContent(L("Executable"), value: path)
                }
                if let uuid = process.executableUUID {
                    LabeledContent(L("Executable UUID"), value: uuid.uuidString)
                }
                LabeledContent(L("Started"), value: SamaeProcessFormat.date(fromUnix: process.startTimeSeconds))
            } header: {
                Text(L("Process"))
            }
            .themedCard()

            Section {
                LabeledContent(L("Physical footprint"), value: SamaeProcessFormat.bytes(process.footprintBytes))
                LabeledContent(L("Peak resident size"), value: SamaeProcessFormat.bytes(process.maximumResidentBytes))
                LabeledContent(L("Live threads"), value: "\(process.threadCount)")
                LabeledContent(L("Suspend count"), value: "\(process.suspendCount)")
                LabeledContent(L("Faults"), value: "\(process.faults)")
                LabeledContent(L("Page-ins"), value: "\(process.pageIns)")
                LabeledContent(L("Copy-on-write faults"), value: "\(process.cowFaults)")
                LabeledContent(L("Was throttled"), value: process.wasThrottled ? L("Yes") : L("No"))
                LabeledContent(L("Did throttle"), value: process.didThrottle ? L("Yes") : L("No"))
                LabeledContent(L("Latency QoS"), value: SamaeProcessFormat.qos(process.latencyQoS))
            } header: {
                Text(L("Memory & Scheduling"))
            }
            .themedCard()

            Section {
                LabeledContent(L("User time"), value: SamaeProcessFormat.secondsText(ticks: process.userTimeTicks))
                LabeledContent(L("System time"), value: SamaeProcessFormat.secondsText(ticks: process.systemTimeTicks))
                LabeledContent(L("Total"), value: SamaeProcessFormat.secondsText(ticks: process.userTimeTicks + process.systemTimeTicks))
            } header: {
                Text(L("CPU Time"))
            }
            .themedCard()

            if let io = process.io {
                Section {
                    LabeledContent(L("Disk reads"), value: SamaeProcessFormat.countAndBytes(count: io.diskReadsCount, bytes: io.diskReadsBytes))
                    LabeledContent(L("Disk writes"), value: SamaeProcessFormat.countAndBytes(count: io.diskWritesCount, bytes: io.diskWritesBytes))
                    LabeledContent(L("Paging"), value: SamaeProcessFormat.countAndBytes(count: io.pagingCount, bytes: io.pagingBytes))
                    LabeledContent(L("Non-paging"), value: SamaeProcessFormat.countAndBytes(count: io.nonPagingCount, bytes: io.nonPagingBytes))
                    LabeledContent(L("Data"), value: SamaeProcessFormat.countAndBytes(count: io.dataCount, bytes: io.dataBytes))
                    LabeledContent(L("Metadata"), value: SamaeProcessFormat.countAndBytes(count: io.metadataCount, bytes: io.metadataBytes))
                } header: {
                    Text(L("I/O"))
                } footer: {
                    Text(L("Cumulative for the lifetime of this process."))
                }
                .themedCard()

                let priorityRows = min(io.priorityCounts.count, io.priorityBytes.count)
                if priorityRows > 0 {
                    Section {
                        ForEach(0..<priorityRows, id: \.self) { index in
                            LabeledContent("Priority \(index)",
                                value: SamaeProcessFormat.countAndBytes(
                                    count: io.priorityCounts[index].uint64Value,
                                    bytes: io.priorityBytes[index].uint64Value))
                        }
                    } header: {
                        Text(L("I/O Priority"))
                    }
                    .themedCard()
                }
            }

            if !process.threads.isEmpty {
                Section {
                    ForEach(Array(process.threads.prefix(128)), id: \.threadID) { thread in
                        let name = thread.name?.isEmpty == false ? thread.name! : "Thread \(thread.threadID)"
                        VStack(alignment: .leading, spacing: 3) {
                            Text(name).font(.callout)
                            Text("\(SamaeProcessFormat.threadState(thread.state)) · QoS \(SamaeProcessFormat.qos(UInt32(thread.effectiveQoS))) · priority \(thread.basePriority)/\(thread.scheduledPriority)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("user \(String(format: "%.3f", SamaeProcessFormat.seconds(ticks: thread.userTimeTicks))) s · system \(String(format: "%.3f", SamaeProcessFormat.seconds(ticks: thread.systemTimeTicks))) s")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text(L("Threads"))
                } footer: {
                    if process.threads.count > 128 {
                        Text(String(format: L("Showing 128 of %d live threads."), process.threads.count))
                    }
                }
                .themedCard()
            }

            Section {
                if loadingMetrics {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(L("Sampling process metrics…"))
                    }
                } else if let metricError {
                    Label(metricError, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(L("Use the refresh button to retry.")).font(.footnote).foregroundStyle(.secondary)
                } else if metricSections.isEmpty {
                    Text(L("No live metrics were returned for this process."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(metricSections, id: \.identifier) { section in
                        ForEach(section.samples, id: \.tag) { sample in
                            LabeledContent(sample.displayName, value: SamaeProcessFormat.metric(sample))
                        }
                    }
                }
            } header: {
                Text(L("Live Metrics"))
            } footer: {
                if metricSections.contains(where: { $0.samples.contains(where: { $0.cumulative }) }) {
                    Text(L("Counters are cumulative for this process."))
                }
            }
            .themedCard()
        }
        .navigationTitle(process.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    loadMetrics()
                } label: {
                    Label(L("Refresh Metrics"), systemImage: "arrow.clockwise")
                }
                .disabled(loadingMetrics)
            }
        }
        .onAppear { loadMetrics() }
    }

    private func loadMetrics() {
        guard !loadingMetrics else { return }
        loadingMetrics = true
        metricError = nil
        let pid = process.pid
        SamaeTerminusProcessTelemetry.sampleLiveMetrics(forPID: pid) { sections, error in
            loadingMetrics = false
            if let sections, !sections.isEmpty {
                metricSections = sections
            } else {
                metricSections = []
                metricError = error?.localizedDescription ?? L("No live metrics were returned.")
            }
        }
    }
}
