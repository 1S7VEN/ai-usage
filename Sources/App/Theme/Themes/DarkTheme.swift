import SwiftUI

// MARK: - Dark Theme

/// The default dark theme with obsidian-slate gradients and cyan-emerald glassmorphism.
public struct DarkTheme: AppThemeProvider {
    // MARK: - Identity

    public let id = "dark"
    public let displayName = "Dark"
    public let icon = "moon.stars.fill"
    public let colorScheme: ColorScheme? = .dark

    // MARK: - Background

    public var backgroundGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.043, green: 0.063, blue: 0.106),
                Color(red: 0.059, green: 0.090, blue: 0.165),
                Color(red: 0.067, green: 0.110, blue: 0.188)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    public var showBackgroundOrbs: Bool { true }

    // MARK: - Cards & Glass

    public var cardGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(0.10),
                Color.white.opacity(0.04)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    public var glassBackground: Color {
        Color.white.opacity(0.08)
    }

    public var glassBorder: Color {
        Color(red: 0.55, green: 0.78, blue: 0.96).opacity(0.20)
    }

    public var glassHighlight: Color {
        Color.white.opacity(0.28)
    }

    public var cardCornerRadius: CGFloat { 16 }
    public var pillCornerRadius: CGFloat { 20 }

    // MARK: - Typography

    public var textPrimary: Color {
        Color.white.opacity(0.95)
    }

    public var textSecondary: Color {
        Color.white.opacity(0.70)
    }

    public var textTertiary: Color {
        Color.white.opacity(0.50)
    }

    public var fontDesign: Font.Design { .rounded }

    // MARK: - Status Colors

    public var statusHealthy: Color { Color(red: 0.133, green: 0.827, blue: 0.651) }
    public var statusWarning: Color { Color(red: 0.984, green: 0.749, blue: 0.141) }
    public var statusCritical: Color { Color(red: 0.984, green: 0.443, blue: 0.522) }
    public var statusDepleted: Color { Color(red: 0.937, green: 0.267, blue: 0.267) }

    // MARK: - Accents

    public var accentPrimary: Color { Color(red: 0.220, green: 0.741, blue: 0.973) }
    public var accentSecondary: Color { Color(red: 0.133, green: 0.827, blue: 0.651) }

    public var accentGradient: LinearGradient {
        LinearGradient(
            colors: [accentSecondary, accentPrimary],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    public var pillGradient: LinearGradient {
        LinearGradient(
            colors: [
                accentPrimary.opacity(0.32),
                Color(red: 0.388, green: 0.400, blue: 0.945).opacity(0.22)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    public var shareGradient: LinearGradient {
        LinearGradient(
            colors: [BaseTheme.goldenGlow, BaseTheme.coralAccent],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    // MARK: - Interactive States

    public var hoverOverlay: Color {
        Color.white.opacity(0.08)
    }

    public var pressedOverlay: Color {
        Color.white.opacity(0.12)
    }

    // MARK: - Progress Bar

    public var progressTrack: Color {
        Color.white.opacity(0.15)
    }

    // MARK: - Initializer

    public init() {}
}
