// SPDX-License-Identifier: GPL-3.0-only
//
//  AppSourceManager.swift
//  Shared repository URL and optional GitHub authentication for Cloud Gallery.
//

import Foundation
import Combine

@MainActor
final class AppSourceManager: ObservableObject {
    static let shared = AppSourceManager()

    nonisolated static let defaultRepoSlug = "Mikasa-san/Samae"
    nonisolated static var prefersCNMirror: Bool { false }

    nonisolated static var currentGitHubToken: String {
        (UserDefaults.standard.string(forKey: "samae_source_github_token") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated static func currentEffectiveRepoSlug() -> String {
        let savedSlug = UserDefaults.standard.string(forKey: "samae_source_repo_slug") ?? defaultRepoSlug
        let cleaned = savedSlug.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "https://github.com/", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return cleaned.contains("/") ? cleaned : defaultRepoSlug
    }

    /// Adds an optional token only for GitHub hosts and the configured repository.
    nonisolated static func applyGitHubAuthIfNeeded(to request: inout URLRequest) {
        let token = currentGitHubToken
        guard !token.isEmpty,
              let url = request.url,
              let host = url.host?.lowercased(),
              host == "raw.githubusercontent.com"
                || host == "api.github.com"
                || host == "github.com"
                || host == "objects.githubusercontent.com" else { return }
        let slugLower = currentEffectiveRepoSlug().lowercased()
        guard url.path.lowercased().contains("/\(slugLower)/") else { return }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    }

    private init() {}

    private var normalizedSlug: String { Self.currentEffectiveRepoSlug() }

    func candidateRawURLs(for relativeRepoPath: String) -> [URL] {
        CloudGalleryManager.buildRepoURLs(pathOrURL: relativeRepoPath, repoSlug: normalizedSlug, branch: "main")
    }
}
