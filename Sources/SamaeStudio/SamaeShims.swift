// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeShims.swift
//  Bridges Samae's vendored engine onto Samae's infrastructure. SparkBridge
//  uses SamaeAccess, which serves PosterBoard through active Terminus tokens
//  first and only falls back to the shared Terminus route when Terminus cannot
//  run. The app-group machinery Samae does not need is dropped here.
//

import Foundation

final class SparkBridge: @unchecked Sendable {
    static let shared = SparkBridge()
    private init() {}

    @discardableResult
    func grantAccess(path: String, requireWrite: Bool = true) -> (Bool, Int64, String) {
        // Route through Samae's single access path: active Terminus tokens
        // first, then the shared Terminus fallback when Terminus is unavailable.
        return SamaeAccess.grant(path) ? (true, 0, "") : (false, 0, "Spark grant failed: \(path)")
    }
    func releaseAccess(path: String) {}
    func hasActiveAccess(path: String) -> Bool { FileManager.default.isReadableFile(atPath: path) }
    var hasUsableAppGroupContainer: Bool { true }
    var activeAppGroup: String { "" }
    @discardableResult func refreshAppGroup() -> String { "" }
}


// MARK: - English-only localization shim
// Replaces the removed SamaeLocalization.swift. Samae ships English for the
// Studio surface (no in-app language switch, no bilingual Chinese strings).

public final class SamaeLocalization: ObservableObject {
    public static let shared = SamaeLocalization()
    private init() {}
    public static var effectiveLanguageCode: String { "en" }
    public static var isEnglish: Bool { true }
    public var isEnglish: Bool { true }
    public var effectiveLocale: Locale { Locale(identifier: "en") }
}
