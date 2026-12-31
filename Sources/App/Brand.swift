// SPDX-License-Identifier: GPL-3.0-only
//
//  Brand.swift
//  App name, links and the L() localization helper.
//

import Foundation
import Combine

/// Looks each string up in the fixed Simplified Chinese localization bundle.
/// Keys are English source strings, and a missing key falls back to English.
func L(_ key: String) -> String { LocalizationManager.shared.string(key) }

/// The app's language is fixed to Simplified Chinese, including under LiveContainer.
final class LocalizationManager: ObservableObject {
    static let shared = LocalizationManager()
    static let key = "Samae.language"

    @Published private(set) var code: String
    private var bundle: Bundle?

    private init() {
        code = "zh-Hans"
        bundle = Self.resolveBundle(for: code)
    }

    /// The `.lproj` bundle for a language code, falling back from a regional
    /// code (en-US) to its base (en). Nil means use the main bundle (system).
    private static func resolveBundle(for code: String) -> Bundle? {
        guard !code.isEmpty else { return nil }
        var candidates = [code]
        if let dash = code.firstIndex(of: "-") { candidates.append(String(code[..<dash])) }
        for c in candidates {
            if let path = Bundle.main.path(forResource: c, ofType: "lproj"),
               let b = Bundle(path: path) { return b }
        }
        return nil
    }

    func string(_ key: String) -> String {
        (bundle ?? Bundle.main).localizedString(forKey: key, value: key, table: nil)
    }
}

enum Brand {
    static let name = "Samae"

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.0"
    }
    static var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
    }

    /// Upstream compatibility string, kept in one place.
    static let osRange = "iOS 26.0 – 27.4 beta 1"
}
