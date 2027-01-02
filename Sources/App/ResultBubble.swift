// SPDX-License-Identifier: GPL-3.0-only
//
//  ResultBubble.swift
//  Unified bottom bubble for result-only notices (success / applied /
//  copied / failure with nothing to choose). Replaces single-OK alerts:
//  the bubble slides up from the bottom, vibrates once, shows a short
//  one/two-line summary (never the old alert's long text verbatim: the
//  first sentence / key reason is kept, the rest is dropped), and
//  dismisses itself. Tapping it dismisses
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
    /// string (the old `alertMessage` pattern). Only drives the icon and
    /// the haptic; the text itself is shown verbatim either way.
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

    var systemImage: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .failure: return "exclamationmark.circle.fill"
        case .info: return "info.circle.fill"
        }
    }

    var iconColor: Color {
        switch self {
        case .success: return .green
        case .failure: return .red
        case .info: return .blue
        }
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
        let title: String?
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
        Task { @MainActor in
            self.enqueue(Item(title: short.title,
                              message: short.message,
                              kind: resolvedKind))
        }
    }

    /// Bubble copy is a short phrase that fits one or two lines:
    /// success stays a brief "done" line, failure keeps its key reason
    /// (first line / first sentence, capped) instead of the whole
    /// multi-paragraph alert text.
    nonisolated static func shortened(title: String?,
                                      message: String) -> (title: String?, message: String) {
        let cleanTitle = (title?.isEmpty == false) ? firstClause(title!, cap: 40) : nil
        if let cleanTitle {
            // Title already names the result; keep only a short reason.
            if message.isEmpty || message == title {
                return (nil, cleanTitle)
            }
            let reason = firstClause(message, cap: max(16, 72 - cleanTitle.count))
            return (cleanTitle, reason)
        }
        return (nil, firstClause(message, cap: 68))
    }

    /// First line, then first sentence/clause, capped with an ellipsis.
    nonisolated static func firstClause(_ text: String, cap: Int) -> String {
        var candidate = text
            .components(separatedBy: .newlines)
            .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })?
            .trimmingCharacters(in: .whitespaces) ?? text
        if candidate.count > cap {
            // Prefer ending at a sentence/clause boundary inside the cap.
            let separators: [String] = ["。", ". ", "！", "! ", "？", "? ", "；", "; ", "，", ", "]
            var best: String?
            for separator in separators {
                if let range = candidate.range(of: separator) {
                    let head = String(candidate[..<range.lowerBound])
                        .trimmingCharacters(in: .whitespaces)
                    if head.count >= 8, head.count <= cap,
                       best == nil || head.count > best!.count {
                        best = head
                    }
                }
            }
            if let best {
                candidate = best
            } else {
                candidate = String(candidate.prefix(cap - 1)) + "…"
            }
        }
        return candidate
    }

    func dismissCurrent() {
        dismissTask?.cancel()
        dismissTask = nil
        advance()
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
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            current = item
        }
        // Copy is already shortened to a line or two; keep it up just
        // long enough to read. Tap dismisses early.
        let length = item.message.count + (item.title?.count ?? 0)
        let seconds = min(6.0, max(2.4, 2.0 + Double(length) / 30.0))
        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.advance()
        }
    }

    private func advance() {
        if queue.isEmpty {
            withAnimation(.easeIn(duration: 0.2)) { current = nil }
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
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: item.kind.systemImage)
                        .font(.title3)
                        .foregroundStyle(item.kind.iconColor)
                    VStack(alignment: .leading, spacing: 2) {
                        if let title = item.title {
                            Text(title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if !item.message.isEmpty {
                            Text(item.message)
                                .font(.subheadline)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.82),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                .padding(.horizontal, 16)
                // Sit above the tab bar.
                .padding(.bottom, 86)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onTapGesture { center.dismissCurrent() }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isStaticText)
            }
        }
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
