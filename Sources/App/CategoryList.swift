// SPDX-License-Identifier: GPL-3.0-only
//
//  CategoryList.swift
//  A modern, themed list shared by the Apps and Themes tabs.
//

import SwiftUI

/// One navigable entry in a category list.
struct SamaeToolEntry: Identifiable {
    var id: String { title }
    let icon: String
    let tint: Color
    let title: String
    let detail: String
    let destination: AnyView
}

struct SamaeCategoryList: View {
    let titleKey: String
    let entries: [SamaeToolEntry]

    @State private var query = ""

    var body: some View {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let results = entries.filter {
            search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) || $0.detail.localizedCaseInsensitiveContains(search)
        }
        List {
            SamaeScrollablePageHeader(title: L(titleKey))
            SamaeSearchField(text: $query, prompt: L("Search options"))
            if results.isEmpty {
                ContentUnavailableView.search(text: search)
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(results) { entry in
                        NavigationLink {
                            entry.destination.toolbar(.visible, for: .navigationBar)
                        } label: {
                            ToolRow(icon: entry.icon, tint: entry.tint, title: entry.title, detail: entry.detail)
                        }
                    }
                }
                .themedCard()
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .samaeHomeScreen()
    }
}
