// [design-system] Semantic tones, overlay z-index contract, and container-width breakpoints built on top of
// `InkBotScale` (`InkBotSpace`, `InkBotRadius`, `InkBotAlpha`) and `InkBotSemanticTint`.

import SwiftUI
import UIKit

/// Explicit z-index stacking contract for overlays inside a shared coordinate space.
nonisolated enum InkBotLayer {
    static let base: Double = 0
    static let sticky: Double = 10
    static let dropdown: Double = 40
    static let popover: Double = 60
    static let dialog: Double = 100
    static let toast: Double = 120
    static let tooltip: Double = 240
}

/// Container-width breakpoints (native SwiftUI equivalent of CSS `@container` queries so reusable cards and rows
/// adapt to their own available width in split panes, inspectors, and popovers instead of platform checks).
nonisolated enum InkBotContainerWidth {
    /// Narrow column: compact inspector, narrow iPhone, or tight card (< 360 pt).
    static let compact: CGFloat = 360
    /// Medium column: standard iPhone / sheet / side panel (< 520 pt).
    static let medium: CGFloat = 520
    /// Wide column: iPad detail / Mac main pane (>= 720 pt).
    static let wide: CGFloat = 720
}

/// Semantic tone shared across `InkBotBadge`, `InkBotBanner`, `InkBotConfirmDialog`, and status indicators.
nonisolated enum InkBotTone: String, CaseIterable, Sendable, Hashable {
    case neutral
    case accent
    case success
    case warning
    case danger

    @MainActor var uiColor: UIColor {
        switch self {
        case .neutral: InkBotPalette.label2
        case .accent: InkBotPalette.tintText
        case .success: InkBotPalette.green
        case .warning: InkBotPalette.orange
        case .danger: InkBotPalette.red
        }
    }

    @MainActor var foregroundColor: Color {
        switch self {
        case .neutral: Color.inkBotLabel2
        case .accent: Color.inkBotTintText
        case .success: Color.inkBotGreen
        case .warning: Color.inkBotOrange
        case .danger: Color.inkBotRed
        }
    }

    @MainActor var softFillColor: Color {
        switch self {
        case .neutral: Color.inkBotControl
        case .accent: Color(uiColor: InkBotSemanticTint.fill(InkBotPalette.tint))
        case .success: Color(uiColor: InkBotSemanticTint.fill(InkBotPalette.green))
        case .warning: Color(uiColor: InkBotSemanticTint.fill(InkBotPalette.orange))
        case .danger: Color(uiColor: InkBotSemanticTint.fill(InkBotPalette.red))
        }
    }

    @MainActor var borderColor: Color {
        switch self {
        case .neutral: Color.inkBotStroke
        case .accent: Color(uiColor: InkBotSemanticTint.border(InkBotPalette.tint))
        case .success: Color(uiColor: InkBotSemanticTint.border(InkBotPalette.green))
        case .warning: Color(uiColor: InkBotSemanticTint.border(InkBotPalette.orange))
        case .danger: Color(uiColor: InkBotSemanticTint.border(InkBotPalette.red))
        }
    }

    var defaultSymbolName: String {
        switch self {
        case .neutral: "info.circle.fill"
        case .accent: "sparkles"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .danger: "xmark.octagon.fill"
        }
    }
}
