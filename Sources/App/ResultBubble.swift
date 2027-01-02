// SPDX-License-Identifier: GPL-3.0-only
//
//  ResultBubble.swift
//  Unified bottom bubble for result-only notices, styled after
//  WQManager's toast: a white capsule centred above the tab bar, black
//  14pt centred text only (no icon, no punctuation), fading/sliding in
//  over 0.25s, holding 1.4s, fading out over 0.3s. Vibrates once.
//  Tapping it dismisses
//  it early. Anything that needs a choice (confirm / cancel / delete /
//  refresh SpringBoard …) stays a real alert and never comes here.
//

import SwiftUI
import UIKit

enum ResultBubbleKind {
    case success
    case failure
    case info

    /// Best-effort classification for callers that only have a message
    /// string (the old `alertMessage` pattern). Only drives the haptic.
    static func inferred(from text: String) -> ResultBubbleKind {
        let lower = text.lowercased()
        let failureHints = [
            "failed", "failure", "error", "could not", "couldn't", "couldn’t",
            "unable", "not active", "no apps were changed",
            "失败", "错误", "无法", "不能", "未通过", "已拒绝", "缺少",
        ]
        if failureHints.contains(where: { lower.contains($0) }) {
            return .failure
        }
        return .success
    }


    var feedbackType: UINotificationFeedbackGenerator.FeedbackType {
        switch self {
        case .success: return .success
        case .failure: return .error
        case .info: return .warning
        }
    }
}

@MainActor
final class ResultBubbleCenter: ObservableObject {
    static let shared = ResultBubbleCenter()

    struct Item: Identifiable, Equatable {
        let id = UUID()
        let message: String
        let kind: ResultBubbleKind
    }

    @Published private(set) var current: Item?
    private var queue: [Item] = []
    private var dismissTask: Task<Void, Never>?

    private init() {}

    /// Safe to call from any thread/context; presentation hops to main.
    nonisolated func show(_ message: String,
                          title: String? = nil,
                          kind: ResultBubbleKind? = nil) {
        let rawMessage = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rawMessage.isEmpty || !(rawTitle ?? "").isEmpty else { return }
        let resolvedKind = kind ?? ResultBubbleKind.inferred(
            from: [rawTitle ?? "", rawMessage].joined(separator: " "))
        let short = Self.shortened(title: rawTitle, message: rawMessage)
        guard !short.isEmpty else { return }
        Task { @MainActor in
            self.enqueue(Item(message: short, kind: resolvedKind))
        }
    }

    /// Bubble copy: one short phrase, no sentence punctuation.
    /// The message wins; the title is only a fallback when there is
    /// no message. Long text keeps its first clause.
    nonisolated static func shortened(title: String?,
                                      message: String) -> String {
        let source = message.isEmpty ? (title ?? "") : message
        return stripPunctuation(firstClause(source, cap: 36))
    }

    nonisolated static func stripPunctuation(_ text: String) -> String {
        let marks = CharacterSet(charactersIn: "。.!！?？;；:：,，、…·•\"'“”‘’()（）[]【】《》<>«»")
        let cleaned = text.unicodeScalars
            .filter { !marks.contains($0) }
            .map { Character($0) }
        return String(cleaned)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    /// First line, then first sentence/clause, capped.
    nonisolated static func firstClause(_ text: String, cap: Int) -> String {
        var candidate = text
            .components(separatedBy: .newlines)
            .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })?
            .trimmingCharacters(in: .whitespaces) ?? text
        if candidate.count > cap {
            let separators: [String] = ["。", ". ", "！", "! ", "？", "? ", "；", "; ", "，", ", "]
            var best: String?
            for separator in separators {
                if let range = candidate.range(of: separator) {
                    let head = String(candidate[..<range.lowerBound])
                        .trimmingCharacters(in: .whitespaces)
                    if head.count >= 6, head.count <= cap,
                       best == nil || head.count > best!.count {
                        best = head
                    }
                }
            }
            candidate = best ?? String(candidate.prefix(cap))
        }
        return candidate
    }

    func dismissCurrent() {
        dismissTask?.cancel()
        dismissTask = nil
        withAnimation(.easeIn(duration: 0.3)) { current = nil }
        if !queue.isEmpty {
            let next = queue.removeFirst()
            dismissTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                self?.present(next)
            }
        }
    }

    private func enqueue(_ item: Item) {
        if current == nil {
            present(item)
        } else {
            // Keep at most a few pending results so a burst of outcomes
            // is shown in order instead of overwriting each other.
            if queue.count >= 3 { queue.removeFirst() }
            queue.append(item)
        }
    }

    private func present(_ item: Item) {
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(item.kind.feedbackType)
        withAnimation(.easeOut(duration: 0.25)) {
            current = item
        }
        // WQManager timing: 0.25s in, 1.4s hold, 0.3s fade out.
        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_650_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.3)) { self?.current = nil }
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.advance()
        }
    }

    private func advance() {
        if queue.isEmpty {
            current = nil
        } else {
            present(queue.removeFirst())
        }
    }
}

/// Bottom bubble overlay. Mounted once on RootView; sheet roots that
/// contain result notices mount it again so the bubble is not hidden
/// behind the sheet (the RootView copy is covered then, not doubled).
struct ResultBubbleOverlay: View {
    @ObservedObject private var center = ResultBubbleCenter.shared

    var body: some View {
        Group {
            if let item = center.current {
                Text(item.message)
                    .font(.system(size: 14))
                    .foregroundStyle(.black)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(Color.white,
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(Color.black.opacity(0.12), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
                    .padding(.horizontal, 24)
                    // Above the tab bar, centred (WQManager: bottom -84).
                    .padding(.bottom, 84)
                    .transition(.offset(y: 12).combined(with: .opacity))
                    .onTapGesture { center.dismissCurrent() }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isStaticText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

extension View {
    /// Mounts the global result bubble over this view.
    func resultBubbleOverlay() -> some View {
        overlay(alignment: .bottom) { ResultBubbleOverlay() }
    }

    /// Converts the old "optional message + single OK alert" pattern:
    /// when `message` becomes non-nil the text is shown as a bottom
    /// bubble (with vibration) and the binding is cleared. Pass
    /// `when: false` while a choice alert (e.g. Refresh SpringBoard /
    /// Later) owns the same message, so the bubble never steals it.
    func resultBubble(message: Binding<String?>,
                      title: String? = nil,
                      when condition: Bool = true) -> some View {
        onChange(of: message.wrappedValue) { _, newValue in
            guard condition, let newValue else { return }
            ResultBubbleCenter.shared.show(newValue, title: title)
            message.wrappedValue = nil
        }
        .onAppear {
            guard condition, let value = message.wrappedValue else { return }
            ResultBubbleCenter.shared.show(value, title: title)
            message.wrappedValue = nil
        }
    }

    /// Bool-flag variant for alerts whose text is fixed at the call
    /// site: `flag` flipping true shows `text` as a bubble and resets.
    func resultBubble(flag: Binding<Bool>,
                      text: String,
                      title: String? = nil,
                      kind: ResultBubbleKind? = nil) -> some View {
        onChange(of: flag.wrappedValue) { _, newValue in
            guard newValue else { return }
            ResultBubbleCenter.shared.show(text, title: title, kind: kind)
            flag.wrappedValue = false
        }
    }

    /// Bool-flag variant with dynamic title/message (the old
    /// `showAlert` + `alertTitle`/`alertMessage` pattern). Pass
    /// `when: false` while a choice alert owns the same flag.
    func resultBubble(flag: Binding<Bool>,
                      title: String,
                      message: String,
                      when condition: Bool = true) -> some View {
        onChange(of: flag.wrappedValue) { _, newValue in
            guard newValue, condition else { return }
            ResultBubbleCenter.shared.show(message, title: title)
            flag.wrappedValue = false
        }
    }
}
