// SPDX-License-Identifier: GPL-3.0-only
//
//  SamaeWidgets.swift
//  Control Center Widget (iOS 18+) for refreshing SpringBoard.
//

import AppIntents
import Foundation
import SwiftUI
import WidgetKit

func L(_ key: String) -> String {
    NSLocalizedString(key, comment: "")
}

final class SamaeLog {
    static let shared = SamaeLog()
    func append(_ line: String) {
        NSLog("[SamaeWidgets] %@", line)
    }
}

@available(iOS 18.0, *)
struct RefreshSpringBoardControl: ControlWidget {
    static let kind = "com.hitori.samae.RefreshSpringBoardControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: RefreshSpringBoardIntent()) {
                Label(L("Refresh SpringBoard"), systemImage: "arrow.triangle.2.circlepath")
            }
        }
        .displayName("Refresh SpringBoard")
        .description("Reload the home screen to apply system changes")
    }
}

@main
struct SamaeWidgetBundle: WidgetBundle {
    var body: some Widget {
        if #available(iOS 18.0, *) {
            RefreshSpringBoardControl()
        }
    }
}
