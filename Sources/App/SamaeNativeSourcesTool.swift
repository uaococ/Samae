// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeNativeSourcesTool.swift
//  Tweak Sources now uses the native runtime's source manager and the
//  source_template package format. Installed JavaScript runs through the
//  native hook runtime rather than Samae's RemoteCall session.
//

import SwiftUI
import UIKit

private struct SamaeNativeSourcesController: UIViewControllerRepresentable {
    let onClose: () -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        SamaeNativeRuntimeCreateSourcesViewController(onClose)
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

private struct SamaeNativeSourcesHost: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SamaeNativeSourcesController(onClose: { dismiss() })
            .ignoresSafeArea()
    }
}

struct SamaeNativeSourcesTool: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage(AppThemeStore.key) private var themeID = "default"
    @State private var showSources = false

    var body: some View {
        List {

            Section {
                Label(L("A source has source.json and tweaks/<Name>/package.json plus tweak.js. The source_template folder in the repository is a ready-to-edit starter."),
                      systemImage: "doc.text")
                    .foregroundStyle(.secondary)
                Label(L("Source addresses must use HTTPS."), systemImage: "lock.fill")
                    .foregroundStyle(.secondary)
                Label(L("Installed JavaScript tweaks run through Samae Native Runtime. Start it from Tweaks & Sources, then tap Inject on its Log tab. Scripts with an app bundle ID appear in the runtime's Apps tab."),
                      systemImage: "bolt.fill")
                    .foregroundStyle(.secondary)
                Label(L("JavaScript tweaks have the same SpringBoard access as native hooks. Only add sources you trust. A bad tweak can freeze or restart SpringBoard."),
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            } header: {
                Text(L("How it works"))
            }
            .themedCard()

            Section {
                Button {
                    showSources = true
                } label: {
                    Label(L("Open Sources"), systemImage: "shippingbox")
                }
                .buttonStyle(SamaeActionStyle(prominent: true))
            } header: {
                Text(L("Sources"))
            } footer: {
                Text(model.isSamaeNativeMode
                     ? L("Samae Native mode is active. Installed scripts start when the native runtime is injected; use its Log tab to inject if needed.")
                     : L("Sources can be added without starting the native runtime. Installed scripts run only after you start the native runtime and inject."))
            }
            .themedCard()
        }
        .navigationTitle(L("Tweak Sources"))
        .navigationBarTitleDisplayMode(.inline)
        .themedScreenBackground(themeID)
        .fullScreenCover(isPresented: $showSources) {
            SamaeNativeSourcesHost()
        }
    }
}
