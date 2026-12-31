// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeTerminusHiddenSpringBoardTool.swift
//  Quick toggles that are not already covered by System Tweaks. This page
//  deliberately does not repeat the central SpringBoard catalog.
//

import SwiftUI

private struct SamaeTerminusHiddenSpringBoardToggle: Identifiable {
    let id: String
    let title: String
    let detail: String
    let key: String
    let path: String
}

private final class SamaeTerminusHiddenSpringBoardModel: ObservableObject {
    @Published var values: [String: Bool] = [:]
    @Published var status = ""
    @Published var busy = false

    let toggles: [SamaeTerminusHiddenSpringBoardToggle] = [
        SamaeTerminusHiddenSpringBoardToggle(
            id: "notesdbg", title: "Notes Debug Mode",
            detail: "Enables Notes' debug mode.",
            key: "DebugModeEnabled",
            path: "/var/mobile/Library/Preferences/com.apple.mobilenotes.plist"),
        SamaeTerminusHiddenSpringBoardToggle(
            id: "reducemotion", title: "Reduce Motion",
            detail: "Minimize UI motion and animations.",
            key: "ReduceMotionEnabled",
            path: "/var/mobile/Library/Preferences/com.apple.Accessibility.plist"),
    ]

    private let managedRoot = "/var/Managed Preferences/mobile"

    func load() {
        var next: [String: Bool] = [:]
        for toggle in toggles {
            next[toggle.id] = readValue(toggle) ?? false
        }
        values = next
    }

    private func readValue(_ toggle: SamaeTerminusHiddenSpringBoardToggle) -> Bool? {
        // The source of truth is cfprefsd, not the file on disk: it caches the
        // domain and may rewrite the plist in its own form, so parsing the file
        // shows a stale value even after the setting took effect. Ask
        // CFPreferences first, then fall back to reading the files.
        let name = (toggle.path as NSString).lastPathComponent
        let domain = name.hasSuffix(".plist") ? String(name.dropLast(6)) : name
        let appID: CFString = (domain == ".GlobalPreferences")
            ? kCFPreferencesAnyApplication : domain as CFString
        for user in [kCFPreferencesCurrentUser, kCFPreferencesAnyUser] {
            if let value = CFPreferencesCopyValue(toggle.key as CFString, appID, user, kCFPreferencesAnyHost) {
                if let bool = value as? Bool { return bool }
                if let number = value as? NSNumber { return number.boolValue }
            }
        }
        let direct = ([toggle.path, managedRoot + "/" + name]
            .compactMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
            .first { !$0.isEmpty })
        guard let data = direct,
              let obj = try? PropertyListSerialization.propertyList(
                from: data, options: [], format: nil),
              let dict = obj as? [String: Any],
              let value = dict[toggle.key] else { return nil }
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        return nil
    }

    func set(_ toggle: SamaeTerminusHiddenSpringBoardToggle, on: Bool) {
        guard !busy else { return }
        busy = true
        status = String(format: L("Writing %@…"), L(toggle.title))
        let snapshot = values
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let result = self.write(toggle, on: on)
            DispatchQueue.main.async {
                self.busy = false
                if result.ok {
                    self.values[toggle.id] = on
                    self.status = String(format: L("%@: %@. Refresh SpringBoard to apply."),
                                         L(toggle.title), on ? L("enabled") : L("removed"))
                } else {
                    self.values = snapshot
                    self.status = String(format: L("%@ failed: %@"), L(toggle.title), result.message)
                }
            }
        }
    }

    private func write(_ toggle: SamaeTerminusHiddenSpringBoardToggle,
                       on: Bool) -> ToolOperationResult {
        let candidates = [toggle.path,
                          managedRoot + "/" + (toggle.path as NSString).lastPathComponent,
                          "/private" + toggle.path]
        let existing = candidates.first(where: {
            FileManager.default.fileExists(atPath: $0)
        })
        // When the preference file does not exist yet, create it in the
        // writable mobile preference domain. Managed Preferences is root-owned
        // and cannot be created without root, so it is only used when it is
        // already present.
        let target = existing ?? toggle.path
        guard SamaeTerminusAccess.ensureAccess() else {
            let reason = SamaeTerminusAccess.statusText
            return ToolOperationResult(ok: false,
                message: reason.isEmpty ? L("Terminus is not active.") : reason)
        }
        var dict: [String: Any] = [:]
        if let existing,
           let data = SamaeTerminusFileBackend.shared.readFile(at: existing), !data.isEmpty {
            guard let obj = try? PropertyListSerialization.propertyList(
                    from: data, options: [], format: nil),
                  let parsed = obj as? [String: Any] else {
                return ToolOperationResult(ok: false,
                    message: String(format: L("%@ is not a dictionary plist"), existing))
            }
            dict = parsed
        }
        if on {
            dict[toggle.key] = true
        } else {
            if dict[toggle.key] == nil {
                return ToolOperationResult(ok: true,
                    message: String(format: L("%@ is already at its default."), toggle.key))
            }
            dict.removeValue(forKey: toggle.key)
        }
        guard let output = try? PropertyListSerialization.data(
            fromPropertyList: dict, format: .binary, options: 0),
            // Never hand a daemon a plist we cannot read back: a malformed
            // com.apple.springboard or .GlobalPreferences file is exactly what
            // keeps SpringBoard from launching (the white-Apple boot loop).
            (try? PropertyListSerialization.propertyList(
                from: output, options: [], format: nil)) is [String: Any] else {
            return ToolOperationResult(ok: false,
                message: String(format: L("could not encode %@"), toggle.key))
        }
        return SamaeTerminusFileBackend.createOrWrite(output, to: target)
    }
}

struct SamaeTerminusHiddenSpringBoardTool: View {
    @StateObject private var model = SamaeTerminusHiddenSpringBoardModel()
    @EnvironmentObject private var app: AppModel

    var body: some View {
            List {

                Section {
                    Button {
                        model.load()
                    } label: {
                        Label(L("Refresh Values"), systemImage: "arrow.clockwise")
                    }
                    .disabled(model.busy)
                    if model.busy {
                        ProgressView()
                    }
                    if !model.status.isEmpty {
                        Text(model.status)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text(L("Hidden Preference Toggles"))
                }
                .themedCard()

                Section {
                    ForEach(model.toggles) { toggle in
                        Toggle(isOn: Binding(
                            get: { model.values[toggle.id] ?? false },
                            set: { model.set(toggle, on: $0) }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L(toggle.title))
                                Text(L(toggle.detail))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .disabled(model.busy || !app.isTerminusUser)
                    }
                } header: {
                    Text(L("SpringBoard & System Switches"))
                } footer: {
                    Text(L("Off removes the key so iOS returns to its default. Most switches need Refresh SpringBoard or a daemon restart to take effect. Switches already covered by System Tweaks are not repeated here."))
                }
                .themedCard()
            }
        .samaeScreen()
        .navigationTitle(L("Hidden SpringBoard Settings"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { model.load() }
    }
}
