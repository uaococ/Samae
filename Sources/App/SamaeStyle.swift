// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeStyle.swift
//  Samae's one fixed visual style and shared SwiftUI surfaces. There is no
//  theme or appearance switching: every color below is a fixed value.
//
import SwiftUI
import UIKit

enum AppInterfaceSize: String {
    case small, medium, large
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

enum SamaeStyle {
    /// The one fixed accent color (formerly the "Ocean" theme accent).
    static let accent = Color(red: 0.00, green: 0.48, blue: 1.00)
    static let flatBackground = Color(red: 242.0 / 255.0, green: 242.0 / 255.0, blue: 242.0 / 255.0)
    static let searchFieldBackground = Color(red: 237.0 / 255.0, green: 237.0 / 255.0, blue: 237.0 / 255.0)

    /// Simplified Chinese is fixed; there is no language picker.
    static func applyFixedLanguage() {
        let defaults = UserDefaults.standard
        defaults.set("zh-Hans", forKey: LocalizationManager.key)
        defaults.set(["zh-Hans"], forKey: "AppleLanguages")
    }
}

/// Home-page title, laid out inside the List row bounds.
struct SamaeHomePageHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.largeTitle.weight(.bold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 2)
            .padding(.bottom, 0)
        .frame(maxWidth: .infinity, alignment: .leading)
        // List row bounds already sit at the card edges; no extra horizontal padding.
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
    }
}

private enum SamaeCardLayout {
    static let horizontalInset: CGFloat = 20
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
            .background(SamaeStyle.searchFieldBackground, in: Capsule())
            .padding(.horizontal, SamaeCardLayout.horizontalInset)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(SamaeStyle.flatBackground)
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
    func samaeScreen() -> some View {
        scrollContentBackground(.hidden)
            .background { SamaeStyle.flatBackground.ignoresSafeArea() }
            .tint(SamaeStyle.accent)
            .accentColor(SamaeStyle.accent)
            .labelStyle(SamaeMonochromeLabelStyle())
            .toolbar(.visible, for: .navigationBar)
            .toolbarBackground(SamaeStyle.flatBackground, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.light, for: .navigationBar)
    }

    func samaeHomeScreen() -> some View {
        listSectionSpacing(12)
            .scrollContentBackground(.hidden)
            .background(SamaeStyle.flatBackground.ignoresSafeArea())
            .tint(SamaeStyle.accent)
            .accentColor(SamaeStyle.accent)
            .labelStyle(SamaeMonochromeLabelStyle())
            .toolbar(.hidden, for: .navigationBar)
    }

    func themedCard() -> some View { modifier(ThemedCard()) }

    /// Unified top-trailing Apply button: large blue capsule, same size everywhere.
    func samaeApplyCapsule() -> some View {
        buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(Color.blue)
            .fontWeight(.semibold)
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
