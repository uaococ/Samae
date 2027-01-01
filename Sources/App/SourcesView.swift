// SPDX-License-Identifier: GPL-3.0-only
//
//  SourcesView.swift
//
//  Font store and Sileo theme/font repositories only. Native tweak sources
//  and app sources are intentionally not part of this fork.
//

import SwiftUI
import UIKit

struct BuiltInSource: Decodable, Identifiable {
    let id: String
    let name: String
    let kind: String
    let purpose: String
    let description: String
    let url: String
    let alternateURL: String?
    let website: String?
    let symbol: String
    let tint: String
}

private struct BuiltInSourceFile: Decodable {
    let sources: [BuiltInSource]
}

@MainActor
final class SourcesModel: ObservableObject {
    @Published var builtIns: [BuiltInSource] = []
    @Published var fontStoreURL = ""

    init() {
        loadBuiltIns()
        refresh()
    }

    private func loadBuiltIns() {
        guard let url = Bundle.main.url(forResource: "BuiltInSources", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(BuiltInSourceFile.self, from: data) else {
            builtIns = []
            return
        }
        builtIns = file.sources
    }

    func refresh() {
        refreshFontStore()
    }

    func refreshFontStore() {
        fontStoreURL = SamaeFontStore.hasCustomSource ? SamaeFontStore.sourceString : ""
    }

    func setFontStore(_ raw: String) -> String? {
        do {
            try SamaeFontStore.setSource(raw)
            refreshFontStore()
            NotificationCenter.default.post(name: .samaeFontStoreSourceChanged, object: nil)
            return nil
        } catch {
            return L("Enter a valid HTTPS font-store index, GitHub repository or owner/repository.")
        }
    }

    func removeFontStore() {
        SamaeFontStore.resetSource()
        refreshFontStore()
        NotificationCenter.default.post(name: .samaeFontStoreSourceChanged, object: nil)
    }
}

extension Notification.Name {
    static let samaeFontStoreSourceChanged = Notification.Name("SamaeFontStoreSourceChanged")
}

struct SourcesView: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @ObservedObject private var sileo = SileoRepoStore.shared
    @StateObject private var model = SourcesModel()
    @State private var showingAdd = false
    @State private var browseSileoKind: SileoPackageKind?

    private var builtInSileoURL: String {
        SileoPackageIndex.normalizeRepositoryURL(SileoPackageIndex.defaultRepository)?.absoluteString
            ?? SileoPackageIndex.defaultRepository
    }

    private var customSileoRepositories: [SileoRepositoryState] {
        sileo.repositories.filter { $0.url.absoluteString != builtInSileoURL }
    }

    var body: some View {
        List {
            Section {
                SamaeTabHero(icon: "shippingbox.fill", tint: .indigo,
                             title: L("Sources"),
                             detail: L("Font store and Sileo theme/font repositories"))
            }
            .samaeBannerRow()

            Section {
                ForEach(model.builtIns) { source in
                    builtInRow(source)
                }
                }
                ForEach(customSileoRepositories) { repository in
                    customSileoRow(repository)
                }
                if !model.fontStoreURL.isEmpty {
                    customFontStoreRow
                }
                Button {
                    showingAdd = true
                } label: {
                    Label(L("Add Source"), systemImage: "plus.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SamaeActionStyle(prominent: true))
            } header: {
                Text(L("Sources"))
            } footer: {
                Text(L("Built-in sources are always available. Added Sileo repositories and a custom font store appear here."))
            }
            .themedCard()
        }
        .navigationTitle(L("Sources"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .task {
            model.refresh()
            await sileo.refreshIfNeeded()
        }
        .sheet(isPresented: $showingAdd) {
            SourceAddSheet(model: model, sileo: sileo)
        }
        .sheet(item: $browseSileoKind) { kind in
            SileoRepoBrowser(kind: kind)
        }
    }

    @ViewBuilder
    private func builtInRow(_ source: BuiltInSource) -> some View {
        switch source.kind {
        case "sileo":
            HStack(spacing: 8) {
                sourceInfo(icon: source.symbol, tint: tint(source.tint),
                           title: source.name, purpose: builtInPurpose(source),
                           detail: source.description, url: source.url)
                Spacer(minLength: 4)
                sileoMenu(defaultURL: true, repositoryID: nil)
            }
        case "fontStore":
            NavigationLink {
                SamaeFontStoreView()
            } label: {
                sourceInfo(icon: source.symbol, tint: tint(source.tint),
                           title: source.name, purpose: builtInPurpose(source),
                           detail: source.description, url: source.url)
            }
        default:
            EmptyView()
        }
    }

    private func customSileoRow(_ repository: SileoRepositoryState) -> some View {
        HStack(spacing: 8) {
            sourceInfo(icon: "shippingbox.fill", tint: .pink,
                       title: repository.label,
                       purpose: L("Themes and fonts (.deb)"),
                       detail: repository.error ?? String(format: L("%d packages"), repository.packages.count),
                       url: repository.url.absoluteString)
            Spacer(minLength: 4)
            sileoMenu(defaultURL: false, repositoryID: repository.id)
        }
    }

    private var customFontStoreRow: some View {
        HStack(spacing: 8) {
            NavigationLink {
                SamaeFontStoreView()
            } label: {
                sourceInfo(icon: "textformat.alt", tint: .green,
                           title: L("Custom font store"),
                           purpose: L("Font store") + " · " + L("Active"),
                           detail: L("Overrides the built-in F0nt-Store until removed."),
                           url: model.fontStoreURL)
            }
            Spacer(minLength: 4)
            Menu {
                Button(role: .destructive) {
                    model.removeFontStore()
                } label: {
                    Label(L("Use Built-in F0nt-Store"), systemImage: "arrow.uturn.backward")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .padding(8)
            }
            .buttonStyle(.borderless)
        }
    }

    private func sileoMenu(defaultURL: Bool, repositoryID: String?) -> some View {
        Menu {
            Button {
                browseSileoKind = .theme
            } label: {
                Label(L("Browse Themes"), systemImage: "paintpalette")
            }
            Button {
                browseSileoKind = .font
            } label: {
                Label(L("Browse Fonts"), systemImage: "textformat")
            }
            if !defaultURL, let repositoryID {
                Divider()
                Button(role: .destructive) {
                    sileo.removeRepository(repositoryID)
                } label: {
                    Label(L("Remove Repository"), systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.title3)
                .padding(8)
        }
        .buttonStyle(.borderless)
    }

    private func sourceInfo(icon: String, tint: Color, title: String, purpose: String,
                            detail: String, url: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            SamaeIconBadge(icon: icon, tint: tint, size: 38)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(title).font(.headline)
                    Text(purpose)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(url)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func tint(_ name: String) -> Color {
        switch name.lowercased() {
        case "blue": return .blue
        case "indigo": return .indigo
        case "teal": return .teal
        case "pink": return .pink
        case "purple": return .purple
        case "orange": return .orange
        case "green": return .green
        default: return .accentColor
        }
    }

    private func builtInPurpose(_ source: BuiltInSource) -> String {
        source.purpose + " · " + L("Built in")
    }
}

private enum AddSourceKind: String, CaseIterable, Identifiable {
    case sileo
    case fontStore

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sileo: return L("Themes and fonts (.deb)")
        case .fontStore: return L("Font store")
        }
    }

    var fieldTitle: String {
        switch self {
        case .sileo: return L("Repository root URL")
        case .fontStore: return L("Font-store index URL")
        }
    }

    var help: String {
        switch self {
        case .sileo:
            return L("Samae reads the repository's Packages index and shows its theme and font packages. The URL is the repository root.")
        case .fontStore:
            return L("Enter https://…/index.json, a GitHub repository URL or owner/repository. This replaces the built-in F0nt-Store default until removed.")
        }
    }
}

private struct SourceAddSheet: View {
    @ObservedObject var model: SourcesModel
    @ObservedObject var sileo: SileoRepoStore
    @Environment(\.dismiss) private var dismiss
    @State private var kind: AddSourceKind = .sileo
    @State private var url = ""
    @State private var busy = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(L("Type"), selection: $kind) {
                        ForEach(AddSourceKind.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                    .pickerStyle(.inline)
                } footer: {
                    Text(kind.help)
                }

                Section {
                    TextField("https://example.com/", text: $url)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text(kind.fieldTitle)
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle(L("Add Source"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Add")) {
                        Task { await add() }
                    }
                    .disabled(busy || url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onChange(of: kind) { _ in errorMessage = nil }
            }
        }
    }

    @MainActor
    private func add() async {
        busy = true
        defer { busy = false }
        errorMessage = nil
        switch kind {
        case .sileo:
            if let error = await sileo.addRepository(url) { errorMessage = error; return }
            dismiss()
        case .fontStore:
            if let error = model.setFontStore(url) { errorMessage = error; return }
            dismiss()
        }
    }
}
