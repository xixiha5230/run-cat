import SwiftUI

enum Palette {
    static let accent = Color(red: 0.0, green: 0.48, blue: 1.0)

    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.106, green: 0.11, blue: 0.145)
            : Color(red: 0.957, green: 0.957, blue: 0.969)
    }

    static func card(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.035)
    }

    static func tile(_ scheme: ColorScheme, hovering: Bool) -> Color {
        if scheme == .dark {
            return Color.white.opacity(hovering ? 0.12 : 0.06)
        }
        return Color.black.opacity(hovering ? 0.09 : 0.04)
    }

    static func stroke(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.07)
    }
}

struct PopoverBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Palette.background(colorScheme)
    }
}
