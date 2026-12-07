import SwiftUI

/// What the popover stands on by default: the theme's gradient, and its
/// orbs when it shows them.
struct ThemeBackdrop: View {
    let theme: any AppThemeProvider

    var body: some View {
        ZStack {
            theme.backgroundGradient.ignoresSafeArea()
            if theme.showBackgroundOrbs {
                GlowOrbs()
            }
        }
    }
}

/// Two soft cyan and emerald ambient glows behind the cards.
struct GlowOrbs: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(red: 0.133, green: 0.827, blue: 0.651).opacity(colorScheme == .dark ? 0.24 : 0.12),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: 120
                        )
                    )
                    .frame(width: 240, height: 240)
                    .offset(x: -60, y: -80)
                    .blur(radius: 40)

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(red: 0.220, green: 0.741, blue: 0.973).opacity(colorScheme == .dark ? 0.22 : 0.12),
                                Color.clear
                            ],
                            center: .center,
                            startRadius: 0,
                            endRadius: 100
                        )
                    )
                    .frame(width: 200, height: 200)
                    .offset(x: geo.size.width - 80, y: geo.size.height - 150)
                    .blur(radius: 30)
            }
        }
    }
}
