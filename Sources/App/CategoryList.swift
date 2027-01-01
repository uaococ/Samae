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

    var body: some View {
        List {
            SamaeHomePageHeader(title: L(titleKey))
            Section {
                ForEach(entries) { entry in
                    NavigationLink {
                        entry.destination.toolbar(.visible, for: .navigationBar)
                    } label: {
                        ToolRow(icon: entry.icon, tint: entry.tint, title: entry.title, detail: entry.detail)
                    }
                }
            }
            .themedCard()
        }
        .samaeHomeScreen()
    }
}
