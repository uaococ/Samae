// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeTerminusSpringBoardTweaksTools.swift
//  Shared Terminus access notice for tool pages.
//

import SwiftUI

struct SamaeTerminusAccessNotice: View {
    let isActive: Bool

    var body: some View {
        if !isActive {
            Section {
                ToolRow(icon: "exclamationmark.triangle.fill", tint: .orange,
                        title: L("Terminus Access"),
                        detail: L("This tool is available only while Terminus access is active."))
            }
            .themedCard()
        }
    }
}

