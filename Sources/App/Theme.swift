import SwiftUI

public struct MudTheme {
    public let colorScheme: ColorScheme?
    public let canvasBackground: Color
    public let surfaceBackground: Color
    public let elevatedBackground: Color
    public let borderColor: Color
    public let primaryText: Color
    public let secondaryText: Color
    public let accent: Color

    public static func resolve(_ mode: String) -> MudTheme {
        switch mode {
        case "dark":
            return MudTheme(
                colorScheme: .dark,
                canvasBackground: Color(red: 0.10, green: 0.11, blue: 0.13),
                surfaceBackground: Color(red: 0.14, green: 0.15, blue: 0.18),
                elevatedBackground: Color(red: 0.18, green: 0.20, blue: 0.24),
                borderColor: Color.white.opacity(0.12),
                primaryText: Color(red: 0.93, green: 0.94, blue: 0.96),
                secondaryText: Color(red: 0.65, green: 0.68, blue: 0.74),
                accent: Color(red: 0.38, green: 0.62, blue: 0.96)
            )
        case "paper":
            return MudTheme(
                colorScheme: .light,
                canvasBackground: Color(red: 0.93, green: 0.91, blue: 0.85),
                surfaceBackground: Color(red: 0.97, green: 0.95, blue: 0.90),
                elevatedBackground: Color(red: 0.99, green: 0.98, blue: 0.94),
                borderColor: Color(red: 0.45, green: 0.38, blue: 0.28).opacity(0.18),
                primaryText: Color(red: 0.20, green: 0.17, blue: 0.13),
                secondaryText: Color(red: 0.44, green: 0.39, blue: 0.32),
                accent: Color(red: 0.22, green: 0.44, blue: 0.64)
            )
        default:
            return MudTheme(
                colorScheme: .light,
                canvasBackground: Color(red: 0.93, green: 0.94, blue: 0.96),
                surfaceBackground: Color.white,
                elevatedBackground: Color(red: 0.98, green: 0.98, blue: 0.99),
                borderColor: Color.black.opacity(0.10),
                primaryText: Color(red: 0.11, green: 0.13, blue: 0.16),
                secondaryText: Color(red: 0.42, green: 0.45, blue: 0.50),
                accent: Color(red: 0.18, green: 0.39, blue: 0.62)
            )
        }
    }
}
