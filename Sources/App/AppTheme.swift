// SPDX-License-Identifier: GPL-3.0-only
//
//  AppTheme.swift
//  Samae's fixed visual style and shared SwiftUI surfaces.
//
import SwiftUI
import UIKit

struct AppTheme: Identifiable, Hashable {
    let id: String
    let name: String
    let accent: Color
    let swatch: [Color]
    var cardColor: Color { .white }
}

enum AppThemeStore {
    static let key = "Samae.appTheme"
    static let fixedThemeID = "systemBlue"
    static let fixedTheme = AppTheme(
        id: fixedThemeID,
        name: "Ocean",
        accent: Color(red: 0.00, green: 0.48, blue: 1.00),
        swatch: [Color(red: 0.00, green: 0.48, blue: 1.00), Color(red: 0.28, green: 0.64, blue: 1.00)]
    )

    /// Keep the legacy lookup API for existing views, but use the selected Ocean palette everywhere.
    static func theme(for id: String) -> AppTheme { fixedTheme }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark
    static let key = "Samae.appAppearance"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .system: return "Automatic"
        case .light:  return "Light"
        case .dark:   return "Dark"
        }
    }
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }
}

enum AppInterfaceSize: String, CaseIterable, Identifiable {
    case small, medium, large
    static let key = "Samae.interfaceSize"
    var id: Self { self }
    var title: String {
        switch self {
        case .small: return L("Small")
        case .medium: return L("Medium")
        case .large: return L("Large")
        }
    }
    func points(_ base: CGFloat) -> CGFloat {
        switch self {
        case .small: return base * 0.85
        case .medium: return base
        case .large: return base * 1.15
        }
    }
    func textSize(relativeTo systemSize: DynamicTypeSize) -> DynamicTypeSize {
        guard self != .medium, !systemSize.isAccessibilitySize else { return systemSize }
        let sizes: [DynamicTypeSize] = [.xSmall, .small, .medium, .large, .xLarge, .xxLarge, .xxxLarge]
        guard let index = sizes.firstIndex(of: systemSize) else { return systemSize }
        let offset = self == .small ? -1 : 1
        return sizes[min(sizes.count - 1, max(0, index + offset))]
    }
    func tileColumns(minimum: CGFloat, spacing: CGFloat = 12, textSize: DynamicTypeSize) -> [GridItem] {
        if textSize.isAccessibilitySize { return [GridItem(.flexible())] }
        let textAllowance: CGFloat = textSize >= .xxLarge ? 1.2 : 1
        return [GridItem(.adaptive(minimum: points(minimum) * textAllowance), spacing: spacing)]
    }
}

extension EnvironmentValues {
    @Entry var samaeInterfaceSize: AppInterfaceSize = .small
}

private struct AdaptiveSamaePicker: ViewModifier {
    @Environment(\.samaeInterfaceSize) private var size
    @Environment(\.dynamicTypeSize) private var textSize

    func body(content: Content) -> some View {
        if size == .large || textSize >= .xLarge {
            content.pickerStyle(.menu)
        } else {
            content.pickerStyle(.segmented)
        }
    }
}

extension View {
    func samaeAdaptivePicker() -> some View { modifier(AdaptiveSamaePicker()) }
}

enum ThemeStyle {
    static let buttonStyleKey = "Samae.buttonStyle"
    static let buttonOpacityKey = "Samae.buttonOpacity"
    static let buttonBorderKey = "Samae.buttonBorder"
    static let cardColorKey = "Samae.cardColorHex"
    static let cardOpacityKey = "Samae.cardOpacity"
    static let bannerOpacityKey = "Samae.bannerOpacity"
    static let defaultCardOpacity = 1.0
    static let defaultBannerOpacity = 0.2
    static let flatBackground = Color(red: 242.0 / 255.0, green: 242.0 / 255.0, blue: 242.0 / 255.0)
    static let searchFieldBackground = Color(red: 237.0 / 255.0, green: 237.0 / 255.0, blue: 237.0 / 255.0)

    static func cardColor(themeID: String, override: String) -> Color { .white }
    static func surfaceOpacity(_ value: Double, reduceTransparency: Bool) -> Double { 1 }

    /// Replaces old saved appearance choices so existing installs also use the fixed design.
    static func applyFixedPreferences() {
        let defaults = UserDefaults.standard
        defaults.set(AppThemeStore.fixedThemeID, forKey: AppThemeStore.key)
        defaults.set(AppAppearance.light.rawValue, forKey: AppAppearance.key)
        defaults.set(AppInterfaceSize.small.rawValue, forKey: AppInterfaceSize.key)
        defaults.set("FFFFFF", forKey: cardColorKey)
        defaults.set(defaultCardOpacity, forKey: cardOpacityKey)
        defaults.set("glass", forKey: buttonStyleKey)
        defaults.set(0.0, forKey: buttonOpacityKey)
        defaults.set(false, forKey: buttonBorderKey)
        defaults.set(IconStyleSetting.isEnabled, forKey: IconStyleSetting.key)
        defaults.set("zh-Hans", forKey: LocalizationManager.key)
        defaults.set(["zh-Hans"], forKey: "AppleLanguages")
    }
}

/// Shared solid backdrop for every page, including the navigation and status-bar safe areas.
struct ThemeBackground: View {
    let themeID: String

    var body: some View {
        ThemeStyle.flatBackground
            .ignoresSafeArea()
    }
}

struct SamaeScrollablePageHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.largeTitle.weight(.bold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .padding(.bottom, 8)
            // Expand the row itself so the leading glyph stays inside the List cell.
            .listRowInsets(SamaeCardLayout.edgeAlignedRowInsets)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

struct SamaeSearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        SamaeSearchInput(text: $text, prompt: prompt)
            .background(ThemeStyle.searchFieldBackground, in: Capsule())
            .padding(.bottom, 8)
            // Expand the row rather than the input, keeping the pill and its contents un-clipped.
            .listRowInsets(SamaeCardLayout.edgeAlignedRowInsets)
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

private enum SamaeCardLayout {
    static let horizontalInset: CGFloat = 20
    static let edgeAlignedRowInsets = EdgeInsets(
        top: 0,
        leading: -horizontalInset,
        bottom: 0,
        trailing: -horizontalInset
    )
}

private struct SamaeSearchInput: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(L(prompt), text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Clear"))
            }
        }
        .font(.body)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity)
        .frame(height: 44)
    }
}

private struct SamaeSafeAreaSearchField: View {
    @Binding var text: String
    let prompt: String

    var body: some View {
        SamaeSearchInput(text: $text, prompt: prompt)
            .background(ThemeStyle.searchFieldBackground, in: Capsule())
            .padding(.horizontal, SamaeCardLayout.horizontalInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(ThemeStyle.flatBackground)
            .zIndex(1)
    }
}

struct ThemedCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listRowBackground(Color.white)
            .labelStyle(SamaeMonochromeLabelStyle())
    }
}

struct SamaeMonochromeLabelStyle: LabelStyle {
    @Environment(\.samaeInterfaceSize) private var interfaceSize

    func makeBody(configuration: Configuration) -> some View {
        let size = interfaceSize.points(42)
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        HStack(spacing: interfaceSize.points(12)) {
            configuration.icon
                .font(.system(size: size * 0.43, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(Color.black)
                .frame(width: size, height: size)
                .background(Color.white, in: shape)
                .overlay(shape.stroke(Color.black.opacity(0.09), lineWidth: 0.75))
                .accessibilityHidden(true)
            configuration.title
        }
    }
}

extension View {
    func themedScreenBackground(_ themeID: String, flatBackground: Bool = false) -> some View {
        scrollContentBackground(.hidden)
            .background { ThemeBackground(themeID: themeID) }
            .tint(AppThemeStore.fixedTheme.accent)
            .accentColor(AppThemeStore.fixedTheme.accent)
            .labelStyle(SamaeMonochromeLabelStyle())
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(ThemeStyle.flatBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.light, for: .navigationBar)
    }

    func samaeHomeScreen() -> some View {
        scrollContentBackground(.hidden)
            .background(ThemeStyle.flatBackground.ignoresSafeArea())
            .tint(AppThemeStore.fixedTheme.accent)
            .accentColor(AppThemeStore.fixedTheme.accent)
            .labelStyle(SamaeMonochromeLabelStyle())
            .toolbar(.hidden, for: .navigationBar)
    }

    func themedCard() -> some View { modifier(ThemedCard()) }

    func samaeScreen() -> some View {
        themedScreenBackground(AppThemeStore.fixedThemeID)
    }

    func samaePanel(_ radius: CGFloat = 18) -> some View {
        background { SamaePanelBackground(radius: radius) }
    }

    func samaeActionSurface(_ radius: CGFloat = 15, prominent: Bool = false, destructive: Bool = false) -> some View {
        modifier(SamaeActionSurfaceStyle(radius: radius, prominent: prominent, destructive: destructive))
    }
}

struct SamaePanelBackground: View {
    var radius: CGFloat = 18
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.white)
    }
}

private struct SamaeActionSurfaceStyle: ViewModifier {
    let radius: CGFloat
    let prominent: Bool
    let destructive: Bool

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .foregroundStyle(destructive ? Color.red : Color.primary)
            .background(Color.clear, in: shape)
            .contentShape(shape)
    }
}

struct SamaeActionStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlSize) private var controlSize
    @Environment(\.samaeInterfaceSize) private var interfaceSize

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, interfaceSize.points(controlSize == .small ? 10 : 16))
            .padding(.vertical, interfaceSize.points(controlSize == .small ? 6 : 10))
            .frame(minHeight: controlSize == .small ? 34 : 44)
            .samaeActionSurface(prominent: prominent, destructive: configuration.role == .destructive)
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

extension View {
    func samaeSearch(text: Binding<String>, prompt: String) -> some View {
        safeAreaInset(edge: .top, spacing: 0) {
            SamaeSafeAreaSearchField(text: text, prompt: prompt)
        }
            .scrollDismissesKeyboard(.interactively)
    }
}
