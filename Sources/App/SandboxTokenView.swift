// SPDX-License-Identifier: GPL-3.0-only
//
//  SandboxTokenView.swift
//  Export the Terminus-issued sandbox tokens ("/" and "/private/var") so
//  they can be pasted into other tools. Tokens are cached per boot and
//  die at reboot; this page never starts Terminus by itself.
//

import SwiftUI
import UIKit

struct SandboxTokenView: View {
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @State private var tokens: [(path: String, line: String)] = []
    @State private var statusMessage: String?
    @State private var failureReason: String?

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    Image(systemName: tokens.isEmpty ? "key.horizontal" : "checkmark.shield.fill")
                        .font(.title3)
                        .foregroundStyle(tokens.isEmpty ? Color.secondary : Color.green)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(!tokens.isEmpty
                             ? L("Terminus tokens issued")
                             : SamaeTerminusAccess.isActive
                                 ? L("Terminus is on, but no export tokens are cached")
                                 : L("Terminus tokens not issued yet"))
                            .font(.body.weight(.semibold))
                        Text(!tokens.isEmpty
                             ? L("Valid for this boot only; they stop working after a restart.")
                             : SamaeTerminusAccess.isActive
                                 ? (failureReason ?? L("Access is live, but the token cache is empty."))
                                 : L("Tap Terminus Access in Settings first. This page does not start it for you."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            .themedCard()

            if !tokens.isEmpty {
                Section(L("Covered Paths")) {
                    ForEach(tokens, id: \.path) { token in
                        HStack {
                            Text(token.path)
                                .font(.body.monospaced())
                            Spacer()
                            Button(L("Copy")) {
                                UIPasteboard.general.string = token.line
                                statusMessage = L("Token copied.")
                            }
                        }
                    }
                }
                .themedCard()

                Section {
                    Button {
                        UIPasteboard.general.string = tokens.map(\.line).joined(separator: "\n")
                        statusMessage = L("All tokens copied.")
                    } label: {
                        Label(L("Copy All Tokens"), systemImage: "doc.on.doc")
                    }
                    .buttonStyle(SamaeActionStyle(prominent: true))
                } footer: {
                    Text(L("Paste into WQManager or another tool to import. Anyone holding a token can use it, so do not send it to other people."))
                }
                .themedCard()
            }
        }
        .navigationTitle(L("Sandbox Token"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .onAppear {
            failureReason = SamaeAccessCore.refreshTerminusTokenCache()
            tokens = SamaeAccessCore.terminusExportTokens
            if !tokens.isEmpty { failureReason = nil }
        }
        .alert(Brand.name, isPresented: Binding(
            get: { statusMessage != nil },
            set: { if !$0 { statusMessage = nil } }
        )) {
            Button(L("OK")) { statusMessage = nil }
        } message: {
            Text(statusMessage ?? "")
        }
    }
}
