// SPDX-License-Identifier: GPL-3.0-only
//
//  RootView.swift
//  Samae root: Tools / Backups / Settings tabs, first-run welcome.
//

import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("Samae.acceptedWelcome.v2") private var acceptedWelcome = false
    @Environment(\.dynamicTypeSize) private var systemTextSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab = 0
    @State private var enteredBackground = false

    var body: some View {
        ZStack {
            TabView(selection: $tab) {
                NavigationStack { ToolsView() }
                    .tabItem { Label(L("Tools"), systemImage: "slider.horizontal.3") }
                    .tag(0)
                NavigationStack { AppsView() }
                    .tabItem { Label(L("Apps"), systemImage: "square.grid.2x2.fill") }
                    .tag(1)
                NavigationStack { WallpapersHome() }
                    .tabItem { Label(L("Wallpapers"), systemImage: "photo.stack.fill") }
                    .tag(2)
                NavigationStack { ThemesView() }
                    .tabItem { Label(L("Themes"), systemImage: "paintpalette.fill") }
                    .tag(3)
                NavigationStack { SettingsView() }
                    .tabItem { Label(L("Settings"), systemImage: "gearshape.fill") }
                    .tag(4)
            }
            .tint(AppThemeStore.fixedTheme.accent)
            .accentColor(AppThemeStore.fixedTheme.accent)

            // First-run welcome is rendered inline, not as a modal sheet.
            startupOverlay

            // Global result bubble (success/failure, no choice to make).
            ResultBubbleOverlay()
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .zIndex(2)

            if model.isPreparingRespring {
                Color.black.ignoresSafeArea().zIndex(2)
            }
            if model.isRespringing {
                RespringView().brightness(-1.0).ignoresSafeArea().zIndex(3)
            }
        }
        .preferredColorScheme(.light)
        .environment(\.samaeInterfaceSize, .small)
        .environment(\.dynamicTypeSize, AppInterfaceSize.small.textSize(relativeTo: systemTextSize))
        .task { await model.bootstrap() }
        .onAppear {
            if RespringBridge.consumePending() {
                model.respring()
            }
            model.resumeTerminusAfterRespring()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                model.resumeTerminusAfterRespring()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                enteredBackground = true
            } else if phase == .active, enteredBackground {
                enteredBackground = false
                model.requireManualAccess()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .samaeTriggerRespring)) { _ in
            _ = RespringBridge.consumePending()
            model.respring()
        }
    }

    @ViewBuilder private var startupOverlay: some View {
        if !acceptedWelcome {
            WelcomeView {
                acceptedWelcome = true
            }
            .transition(.opacity)
            .zIndex(1)
        }
    }
}

/// App icon rendered as a small rounded logo for headers.
struct BrandMark: View {
    var size: CGFloat = 44
    var body: some View {
        Image("AppMark")
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
            .accessibilityHidden(true)
    }
}
