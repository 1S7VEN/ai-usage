import SwiftUI

// MARK: - Light Theme

/// Light theme with crisp porcelain cool-white tones and cyan-emerald telemetry accents.
public struct LightTheme: AppThemeProvider {
    // MARK: - Identity

    public let id = "light"
    public let displayName = "Light"
    public let icon = "sun.max.fill"
    public let colorScheme: ColorScheme? = .light

    // MARK: - Background

    public var backgroundGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.973, green: 0.980, blue: 0.988),
                Color(red: 0.945, green: 0.961, blue: 0.976),
                Color(red: 0.925, green: 0.949, blue: 0.973)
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
                Color.white.opacity(0.96),
                Color.white.opacity(0.88)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    public var glassBackground: Color {
        Color.white.opacity(0.86)
    }

    public var glassBorder: Color {
        Color(red: 0.05, green: 0.46, blue: 0.68).opacity(0.14)
    }

    public var glassHighlight: Color {
        Color.white.opacity(0.95)
    }

    public var cardCornerRadius: CGFloat { 16 }
    public var pillCornerRadius: CGFloat { 20 }

    // MARK: - Typography

    public var textPrimary: Color {
        Color(red: 0.059, green: 0.090, blue: 0.165)
    }

    public var textSecondary: Color {
        Color(red: 0.278, green: 0.333, blue: 0.412)
    }

    public var textTertiary: Color {
        Color(red: 0.392, green: 0.455, blue: 0.545)
    }

    public var fontDesign: Font.Design { .rounded }

    // MARK: - Status Colors (richer for light mode)

    public var statusHealthy: Color {
        Color(red: 0.051, green: 0.580, blue: 0.533)
    }

    public var statusWarning: Color {
        Color(red: 0.851, green: 0.467, blue: 0.024)
    }

    public var statusCritical: Color {
        Color(red: 0.882, green: 0.114, blue: 0.282)
    }

    public var statusDepleted: Color {
        Color(red: 0.725, green: 0.110, blue: 0.110)
    }

    // MARK: - Accents (more saturated for light mode)

    public var accentPrimary: Color {
        Color(red: 0.008, green: 0.518, blue: 0.780)
    }

    public var accentSecondary: Color {
        Color(red: 0.051, green: 0.580, blue: 0.533)
    }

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
                accentSecondary.opacity(0.45),
                accentPrimary.opacity(0.28)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    public var shareGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(red: 0.92, green: 0.72, blue: 0.28),
                Color(red: 0.88, green: 0.52, blue: 0.35)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    // MARK: - Interactive States

    public var hoverOverlay: Color {
        accentPrimary.opacity(0.08)
    }

    public var pressedOverlay: Color {
        accentPrimary.opacity(0.15)
    }

    // MARK: - Progress Bar

    public var progressTrack: Color {
        accentPrimary.opacity(0.12)
    }

    // MARK: - Initializer

    public init() {}
}
