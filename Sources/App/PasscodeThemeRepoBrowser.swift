// SPDX-License-Identifier: GPL-3.0-only
//
//  PasscodeThemeRepoBrowser.swift
//  Online passcode theme repos (Cowabunga format, .passthm), with a custom
//  JSON URL, grid/list views, and on-device saving of downloaded themes.
//  Used by the passcode and dialer theme pages.
//

import SwiftUI
import UIKit

enum PasscodeThemeError: LocalizedError {
    case invalidInput(String)
    case io(String)
    var errorDescription: String? {
        switch self {
        case .invalidInput(let m), .io(let m): return m
        }
    }
}

// MARK: - Model

struct PasscodeTheme: Codable, Identifiable, Hashable {
    let name: String
    let description: String?
    let url: String
    let preview: String?
    let version: String?
    struct Contact: Codable, Hashable { let Twitter: String?; let GitHub: String? }
    let contact: Contact?

    var id: String { name }

    /// Developer handle to credit (Twitter preferred, then GitHub).
    var authorHandle: String? {
        if let t = contact?.Twitter, !t.trimmingCharacters(in: .whitespaces).isEmpty { return t }
        if let g = contact?.GitHub, !g.trimmingCharacters(in: .whitespaces).isEmpty { return g }
        return nil
    }
    var authorIsTwitter: Bool { !(contact?.Twitter ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    /// Tappable profile URL built from the handle (bare handle, @handle, or URL).
    var authorURL: URL? {
        func normalize(_ raw: String, host: String) -> URL? {
            let v = raw.trimmingCharacters(in: .whitespaces)
            if v.isEmpty { return nil }
            if v.hasPrefix("http://") || v.hasPrefix("https://") { return URL(string: v) }
            let handle = v.hasPrefix("@") ? String(v.dropFirst()) : v
            return URL(string: "https://\(host)/\(handle)")
        }
        if let t = contact?.Twitter, let u = normalize(t, host: "x.com") { return u }
        if let g = contact?.GitHub, let u = normalize(g, host: "github.com") { return u }
        return nil
    }
}

// MARK: - Theme kind

enum ThemeKind {
    case passcode

    var defaultRepoURL: String {
        "https://raw.githubusercontent.com/sourcelocation/Cowabunga-theme-repo/refs/heads/main/passcode-themes.json"
    }
    var customURLKey: String { "passcodeThemeRepoURL" }
    var savedSubdir: String { "passcode" }
    var fileExtension: String { "passthm" }
    var title: String { L("Passcode Themes") }
}

// MARK: - Saved themes on disk

enum ThemeStorage {
    static func dir(_ kind: ThemeKind) -> URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Samae/SavedThemes/\(kind.savedSubdir)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func saved(_ kind: ThemeKind) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: dir(kind), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
    }

    @discardableResult
    static func save(_ src: URL, kind: ThemeKind, name: String) throws -> URL {
        let ext = src.pathExtension.isEmpty ? kind.fileExtension : src.pathExtension
        let safe = name.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespaces)
        let dest = dir(kind).appendingPathComponent("\(safe.isEmpty ? "theme" : safe).\(ext)")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.copyItem(at: src, to: dest)
        return dest
    }

    static func delete(_ url: URL) { try? FileManager.default.removeItem(at: url) }
}

// MARK: - Repo service + theme reading

enum PasscodeThemeRepo {
    static func savedCustomURL(_ kind: ThemeKind) -> String {
        UserDefaults.standard.string(forKey: kind.customURLKey) ?? ""
    }
    static func setCustomURL(_ value: String, _ kind: ThemeKind) {
        UserDefaults.standard.set(value, forKey: kind.customURLKey)
    }

    static func fetch(from urlString: String) async throws -> (themes: [PasscodeTheme], base: URL) {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            throw PasscodeThemeError.invalidInput(L("Invalid repository URL."))
        }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
            throw PasscodeThemeError.io(L("Could not load the repository."))
        }
        let themes = try JSONDecoder().decode([PasscodeTheme].self, from: data)
        return (themes, url.deletingLastPathComponent())
    }

    static func absoluteURL(_ relative: String, base: URL) -> URL? {
        if let direct = URL(string: relative), direct.scheme != nil { return direct }
        return URL(string: relative, relativeTo: base)?.absoluteURL
    }

    /// Downloads a theme file to a temporary location.
    static func download(from url: URL) async throws -> URL {
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode else {
            throw PasscodeThemeError.io(L("Could not download the theme."))
        }
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(url.pathExtension.isEmpty ? "dat" : url.pathExtension)
        try data.write(to: dest, options: .atomic)
        return dest
    }

}

// MARK: - Generic theme browser (grid / list + saved)

struct ThemeRepoBrowser: View {
    let kind: ThemeKind
    var onPasscode: ((URL) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage("Samae.themeRepoGrid") private var gridMode = true
    @State private var repoURL: String
    @State private var themes: [PasscodeTheme] = []
    @State private var base: URL?
    @State private var loading = false
    @State private var working: String?
    @State private var error: String?
    @State private var savedURLs: [URL] = []
    @State private var query = ""
    @State private var editSource = false

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var filteredThemes: [PasscodeTheme] {
        guard !term.isEmpty else { return themes }
        return themes.filter {
            $0.name.localizedStandardContains(term)
                || ($0.description ?? "").localizedStandardContains(term)
                || ($0.authorHandle ?? "").localizedStandardContains(term)
        }
    }

    private var filteredSaved: [URL] {
        guard !term.isEmpty else { return savedURLs }
        return savedURLs.filter { $0.deletingPathExtension().lastPathComponent.localizedStandardContains(term) }
    }

    init(kind: ThemeKind, onPasscode: ((URL) -> Void)? = nil) {
        self.kind = kind
        self.onPasscode = onPasscode
        let saved = PasscodeThemeRepo.savedCustomURL(kind)
        _repoURL = State(initialValue: saved.isEmpty ? kind.defaultRepoURL : saved)
    }

    var body: some View {
        NavigationStack {
            List {
                if term.isEmpty {

                    Section(L("Theme Source")) {
                        DisclosureGroup(isExpanded: $editSource) {
                            TextField(L("Repository JSON URL"), text: $repoURL)
                                .keyboardType(.URL)
                                .textContentType(.URL)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .onSubmit { if !loading && working == nil { Task { await load() } } }

                            Button(L("Load Source"), systemImage: "arrow.down.circle") {
                                Task { await load() }
                            }
                            .disabled(loading || working != nil || repoURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                            Button(L("Reset to default source"), systemImage: "arrow.uturn.backward") {
                                repoURL = kind.defaultRepoURL
                                PasscodeThemeRepo.setCustomURL("", kind)
                                Task { await load() }
                            }
                            .disabled(loading || working != nil)
                        } label: {
                            ToolRow(icon: "link", tint: .blue, title: L("Repository"),
                                    detail: base?.host ?? URL(string: repoURL)?.host ?? L("Custom JSON source"))
                        }
                    }
                    .themedCard()
                }

                if let error { Text(error).foregroundStyle(.red) }

                if !filteredSaved.isEmpty {
                    Section(L("Saved")) {
                        ForEach(filteredSaved, id: \.self) { url in
                            Button { Task { await useSaved(url) } } label: {
                                ToolRow(icon: "archivebox.fill", tint: .indigo,
                                        title: url.deletingPathExtension().lastPathComponent,
                                        detail: L("Saved theme"))
                            }
                            .buttonStyle(.plain)
                            .disabled(working != nil)
                        }
                        .onDelete { offsets in
                            let visible = filteredSaved
                            for index in offsets { ThemeStorage.delete(visible[index]) }
                            savedURLs = ThemeStorage.saved(kind)
                        }
                    }
                    .themedCard()
                }

                if loading && themes.isEmpty {
                    Section { ProgressView(L("Loading themes…")) }.themedCard()
                } else if !filteredThemes.isEmpty {
                    Section(L("Online")) {
                        if gridMode { gridContent } else { listContent }
                    }
                    .themedCard()
                } else if !term.isEmpty && filteredSaved.isEmpty {
                    ContentUnavailableView.search(text: term)
                        .listRowBackground(Color.clear)
                } else if term.isEmpty {
                    ContentUnavailableView(L("No online themes"), systemImage: "square.grid.2x2")
                        .listRowBackground(Color.clear)
                }
            }
            .navigationTitle(L(kind.title))
            .samaeScreen()
            .samaeSearch(text: $query, prompt: L("Search themes"))
            .refreshable { await load() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Done")) { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        gridMode.toggle()
                    } label: {
                        Label(gridMode ? L("List View") : L("Grid View"),
                              systemImage: gridMode ? "list.bullet" : "square.grid.2x2")
                    }
                }
            }
            .overlay {
                if let working {
                    VStack(spacing: 10) { ProgressView(); Text(working).font(.footnote).foregroundStyle(.secondary) }
                        .padding(20).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
            .task {
                savedURLs = ThemeStorage.saved(kind)
                if themes.isEmpty { await load() }
            }
        }
    }

    private var gridContent: some View {
        let columns = dynamicTypeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.adaptive(minimum: 132), spacing: 12)]
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(filteredThemes) { theme in
                VStack(alignment: .leading, spacing: 8) {
                    Button { Task { await pick(theme) } } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            preview(theme)
                                .frame(height: 128)
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                            Text(theme.name).font(.headline).foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(working != nil || loading)
                    authorCredit(theme)
                }
                .padding(10)
                .samaePanel(16)
            }
        }
        .padding(.vertical, 4)
    }

    private var listContent: some View {
        ForEach(filteredThemes) { theme in
            VStack(alignment: .leading, spacing: 6) {
                Button { Task { await pick(theme) } } label: {
                    HStack(spacing: 12) {
                        preview(theme).frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 11))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(theme.name).font(.headline).foregroundStyle(.primary)
                            if let detail = theme.description, !detail.isEmpty {
                                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.down.circle").foregroundStyle(.tint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(working != nil || loading)
                authorCredit(theme)
            }
            .padding(.vertical, 4)
        }
    }

    /// Tappable developer credit — opens the theme author's X or GitHub profile.
    @ViewBuilder
    private func authorCredit(_ theme: PasscodeTheme) -> some View {
        if let handle = theme.authorHandle, let url = theme.authorURL {
            let shown = theme.authorIsTwitter
                ? (handle.hasPrefix("@") ? handle : "@\(handle)")
                : handle
            Link(destination: url) {
                Label(shown, systemImage: theme.authorIsTwitter ? "at" : "chevron.left.forwardslash.chevron.right")
                    .font(.caption2).foregroundStyle(.tint).lineLimit(1)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func preview(_ theme: PasscodeTheme) -> some View {
        if let p = theme.preview, let b = base, let url = PasscodeThemeRepo.absoluteURL(p, base: b) {
            AsyncImage(url: url) { phase in
                if let image = phase.image { image.resizable().scaledToFill() }
                else { Color(.secondarySystemFill) }
            }
        } else {
            ZStack { Color(.secondarySystemFill); Image(systemName: "paintpalette").foregroundStyle(.secondary) }
        }
    }

    // MARK: Actions

    private func load() async {
        guard !loading, working == nil else { return }
        loading = true; error = nil
        defer { loading = false }
        do {
            let trimmed = repoURL.trimmingCharacters(in: .whitespaces)
            let (list, baseURL) = try await PasscodeThemeRepo.fetch(from: trimmed)
            themes = list; base = baseURL
            PasscodeThemeRepo.setCustomURL(trimmed == kind.defaultRepoURL ? "" : trimmed, kind)
        } catch { self.error = error.localizedDescription }
    }

    private func pick(_ theme: PasscodeTheme) async {
        guard let b = base, let url = PasscodeThemeRepo.absoluteURL(theme.url, base: b) else {
            error = L("This theme has no valid download URL."); return
        }
        working = L("Downloading") + " \(theme.name)…"
        defer { working = nil }
        do {
            let tmp = try await PasscodeThemeRepo.download(from: url)
            let saved = try ThemeStorage.save(tmp, kind: kind, name: theme.name)
            try? FileManager.default.removeItem(at: tmp)
            savedURLs = ThemeStorage.saved(kind)
            try await handle(saved)
        } catch { self.error = error.localizedDescription }
    }

    private func useSaved(_ url: URL) async {
        working = L("Loading") + "…"
        defer { working = nil }
        do { try await handle(url) }
        catch { self.error = error.localizedDescription }
    }

    private func handle(_ fileURL: URL) async throws {
        onPasscode?(fileURL)
        dismiss()
    }
}

