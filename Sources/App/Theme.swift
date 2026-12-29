import Foundation
import SwiftUI

public struct MudThemeRGB: Equatable, Hashable {
    public let r: Double
    public let g: Double
    public let b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = min(max(r, 0), 1)
        self.g = min(max(g, 0), 1)
        self.b = min(max(b, 0), 1)
    }

    public init(hex: UInt32) {
        self.r = Double((hex >> 16) & 0xFF) / 255.0
        self.g = Double((hex >> 8) & 0xFF) / 255.0
        self.b = Double(hex & 0xFF) / 255.0
    }

    public var color: Color {
        Color(red: r, green: g, blue: b)
    }

    public func color(opacity: Double) -> Color {
        Color(red: r, green: g, blue: b, opacity: min(max(opacity, 0), 1))
    }

    public func mix(with other: MudThemeRGB, amount: Double) -> MudThemeRGB {
        let t = min(max(amount, 0), 1)
        return MudThemeRGB(
            r: r + (other.r - r) * t,
            g: g + (other.g - g) * t,
            b: b + (other.b - b) * t
        )
    }
}

public struct MudThemeColorPreset: Identifiable, Hashable {
    public let id: String
    public let label: String
    public let lightHex: UInt32
    public let darkHex: UInt32

    public init(id: String, label: String, lightHex: UInt32, darkHex: UInt32) {
        self.id = id
        self.label = label
        self.lightHex = lightHex
        self.darkHex = darkHex
    }

    public var lightColor: Color { MudThemeRGB(hex: lightHex).color }
    public var darkColor: Color { MudThemeRGB(hex: darkHex).color }
}

public struct MudTheme {
    // MARK: - 兼容旧版属性
    public let colorScheme: ColorScheme?
    public let canvasBackground: Color
    public let surfaceBackground: Color
    public let elevatedBackground: Color
    public let borderColor: Color
    public let primaryText: Color
    public let secondaryText: Color
    public let accent: Color

    // MARK: - 对齐 GPUI 的完整语义 Token
    public let isDark: Bool
    public let isPaper: Bool
    public let bg: Color
    public let surface: Color
    public let stage: Color
    public let surfaceAlt: Color
    public let ink: Color
    public let muted: Color
    public let accentBg: Color
    public let accentText: Color
    public let onAccent: Color
    public let hoverBg: Color
    public let danger: Color
    public let dangerBg: Color

    // MARK: - 用于测试与精确对比度校验的 RGB 数值
    public let bgRGB: MudThemeRGB
    public let surfaceRGB: MudThemeRGB
    public let accentRGB: MudThemeRGB
    public let accentTextRGB: MudThemeRGB
    public let onAccentRGB: MudThemeRGB

    /// 与 GPUI `desktop/src/gpui_desktop/settings/mod.rs` & `kit/theme.rs` 完全一致的 12 色预设。
    public static let themeColorPresets: [MudThemeColorPreset] = [
        MudThemeColorPreset(id: "orange", label: "橙色", lightHex: 0xFA8C16, darkHex: 0xD87A16),
        MudThemeColorPreset(id: "blue", label: "蓝色", lightHex: 0x1677FF, darkHex: 0x1668DC),
        MudThemeColorPreset(id: "purple", label: "紫色", lightHex: 0x722ED1, darkHex: 0x642AB5),
        MudThemeColorPreset(id: "cyan", label: "青色", lightHex: 0x13C2C2, darkHex: 0x13A8A8),
        MudThemeColorPreset(id: "green", label: "绿色", lightHex: 0x52C41A, darkHex: 0x49AA19),
        MudThemeColorPreset(id: "magenta", label: "洋红", lightHex: 0xEB2F96, darkHex: 0xCB2B83),
        MudThemeColorPreset(id: "red", label: "红色", lightHex: 0xF5222D, darkHex: 0xD32029),
        MudThemeColorPreset(id: "volcano", label: "火山红", lightHex: 0xFA541C, darkHex: 0xD84A1B),
        MudThemeColorPreset(id: "geekblue", label: "极客蓝", lightHex: 0x2F54EB, darkHex: 0x2B4ACB),
        MudThemeColorPreset(id: "gold", label: "金色", lightHex: 0xFAAD14, darkHex: 0xD89614),
        MudThemeColorPreset(id: "lime", label: "青柠", lightHex: 0xA0D911, darkHex: 0x8BBB11),
        MudThemeColorPreset(id: "yellow", label: "黄色", lightHex: 0xFADB14, darkHex: 0xD8BD14),
    ]

    // MARK: - WCAG 相对亮度与对比度计算

    private static func srgbToLinear(_ c: Double) -> Double {
        let clamped = min(max(c, 0), 1)
        if clamped <= 0.04045 {
            return clamped / 12.92
        }
        return pow((clamped + 0.055) / 1.055, 2.4)
    }

    public static func relativeLuminance(_ rgb: MudThemeRGB) -> Double {
        0.2126 * srgbToLinear(rgb.r)
            + 0.7152 * srgbToLinear(rgb.g)
            + 0.0722 * srgbToLinear(rgb.b)
    }

    public static func contrastRatio(_ a: MudThemeRGB, _ b: MudThemeRGB) -> Double {
        let la = relativeLuminance(a)
        let lb = relativeLuminance(b)
        let hi = max(la, lb)
        let lo = min(la, lb)
        return (hi + 0.05) / (lo + 0.05)
    }

    private static func computeAccentTextRGB(
        accent: MudThemeRGB,
        bg: MudThemeRGB,
        surface: MudThemeRGB,
        isDark: Bool
    ) -> MudThemeRGB {
        if isDark {
            return accent.mix(with: MudThemeRGB(hex: 0xFFFFFF), amount: 0.38)
        }
        let luma = 0.2126 * accent.r + 0.7152 * accent.g + 0.0722 * accent.b
        if luma <= 0.56 {
            return accent
        }
        // 亮色/纸质浅主题色（如 yellow/lime/gold）在浅底上对比度偏低，向深墨色压暗至 WCAG AA (>= 4.6:1)。
        let darkInk = MudThemeRGB(hex: 0x111827)
        let warmPaper = MudThemeRGB(hex: 0xFFFCF5)
        func minBgContrast(_ c: MudThemeRGB) -> Double {
            min(
                contrastRatio(c, surface),
                min(contrastRatio(c, bg), contrastRatio(c, warmPaper))
            )
        }
        if minBgContrast(accent) >= 4.6 {
            return accent
        }
        var lo = 0.0
        var hi = 1.0
        for _ in 0..<16 {
            let mid = (lo + hi) * 0.5
            if minBgContrast(accent.mix(with: darkInk, amount: mid)) >= 4.6 {
                hi = mid
            } else {
                lo = mid
            }
        }
        return accent.mix(with: darkInk, amount: hi)
    }

    private static func computeOnAccentRGB(accent: MudThemeRGB) -> MudThemeRGB {
        let luma = 0.2126 * accent.r + 0.7152 * accent.g + 0.0722 * accent.b
        return luma > 0.62 ? MudThemeRGB(hex: 0x111827) : MudThemeRGB(hex: 0xFFFFFF)
    }

    // MARK: - 兼容旧版单参数入口

    public static func resolve(_ mode: String) -> MudTheme {
        if mode == "paper" {
            return resolve(colorMode: "light", uiPalette: "paper", themeColor: "geekblue", systemIsDark: false)
        }
        return resolve(colorMode: mode, uiPalette: "default", themeColor: "geekblue", systemIsDark: false)
    }

    // MARK: - 三轴正交配色解析

    public static func resolve(
        colorMode: String,
        uiPalette: String,
        themeColor: String,
        systemIsDark: Bool
    ) -> MudTheme {
        let normalizedMode: String
        let effectivePalette: String
        if colorMode == "paper" {
            normalizedMode = "light"
            effectivePalette = "paper"
        } else {
            normalizedMode = colorMode
            effectivePalette = uiPalette == "paper" ? "paper" : "default"
        }

        let isDark = normalizedMode == "dark" || (normalizedMode == "auto" && systemIsDark)
        let isPaper = effectivePalette == "paper"
        let preferredScheme: ColorScheme? = normalizedMode == "auto" ? nil : (isDark ? .dark : .light)

        let bgRGB: MudThemeRGB
        let surfaceRGB: MudThemeRGB
        let stageRGB: MudThemeRGB
        let surfaceAltRGB: MudThemeRGB
        let borderRGB: MudThemeRGB
        let inkRGB: MudThemeRGB
        let mutedRGB: MudThemeRGB
        let dangerRGB: MudThemeRGB
        let dangerAlpha: Double
        let hoverColor: Color

        if isPaper {
            bgRGB = MudThemeRGB(hex: isDark ? 0x1C1B19 : 0xF5F0E6)
            surfaceRGB = MudThemeRGB(hex: isDark ? 0x262522 : 0xFFFCF5)
            stageRGB = MudThemeRGB(hex: isDark ? 0x121110 : 0xE8E0CE)
            surfaceAltRGB = MudThemeRGB(hex: isDark ? 0x302E2A : 0xEDE5D4)
            borderRGB = MudThemeRGB(hex: isDark ? 0x35332F : 0xE6DDCC)
            inkRGB = MudThemeRGB(hex: isDark ? 0xEBE7E0 : 0x2A2723)
            mutedRGB = MudThemeRGB(hex: isDark ? 0xA39D93 : 0x857E74)
            dangerRGB = MudThemeRGB(hex: isDark ? 0xFF8A7A : 0xC2410C)
            dangerAlpha = 0.14
            hoverColor = inkRGB.color(opacity: isDark ? 0.07 : 0.06)
        } else if isDark {
            bgRGB = MudThemeRGB(hex: 0x12141A)
            surfaceRGB = MudThemeRGB(hex: 0x1B1E27)
            stageRGB = MudThemeRGB(hex: 0x3A4050)
            surfaceAltRGB = MudThemeRGB(hex: 0x252932)
            borderRGB = MudThemeRGB(hex: 0x2A2F3B)
            inkRGB = MudThemeRGB(hex: 0xE8EAED)
            mutedRGB = MudThemeRGB(hex: 0x9AA3B5)
            dangerRGB = MudThemeRGB(hex: 0xFF7B82)
            dangerAlpha = 0.18
            hoverColor = Color.white.opacity(0.07)
        } else {
            bgRGB = MudThemeRGB(hex: 0xF3F4F6)
            surfaceRGB = MudThemeRGB(hex: 0xFFFFFF)
            stageRGB = MudThemeRGB(hex: 0xD1D5DB)
            surfaceAltRGB = MudThemeRGB(hex: 0xE5E7EB)
            borderRGB = MudThemeRGB(hex: 0xE5E7EB)
            inkRGB = MudThemeRGB(hex: 0x111827)
            mutedRGB = MudThemeRGB(hex: 0x6B7280)
            dangerRGB = MudThemeRGB(hex: 0xDC2626)
            dangerAlpha = 0.12
            hoverColor = MudThemeRGB(hex: 0x111827).color(opacity: 0.06)
        }

        let preset = themeColorPresets.first(where: { $0.id == themeColor })
            ?? MudThemeColorPreset(id: "geekblue", label: "极客蓝", lightHex: 0x2F54EB, darkHex: 0x2B4ACB)
        let accentRGB = MudThemeRGB(hex: isDark ? preset.darkHex : preset.lightHex)
        let accentTextRGB = computeAccentTextRGB(accent: accentRGB, bg: bgRGB, surface: surfaceRGB, isDark: isDark)
        let onAccentRGB = computeOnAccentRGB(accent: accentRGB)

        let bgColor = bgRGB.color
        let surfaceColor = surfaceRGB.color
        let stageColor = stageRGB.color
        let surfaceAltColor = surfaceAltRGB.color
        let borderColor = borderRGB.color
        let inkColor = inkRGB.color
        let mutedColor = mutedRGB.color
        let accentColor = accentRGB.color

        return MudTheme(
            colorScheme: preferredScheme,
            canvasBackground: stageColor,
            surfaceBackground: surfaceColor,
            elevatedBackground: surfaceAltColor,
            borderColor: borderColor,
            primaryText: inkColor,
            secondaryText: mutedColor,
            accent: accentColor,
            isDark: isDark,
            isPaper: isPaper,
            bg: bgColor,
            surface: surfaceColor,
            stage: stageColor,
            surfaceAlt: surfaceAltColor,
            ink: inkColor,
            muted: mutedColor,
            accentBg: accentRGB.color(opacity: isDark ? 0.18 : 0.13),
            accentText: accentTextRGB.color,
            onAccent: onAccentRGB.color,
            hoverBg: hoverColor,
            danger: dangerRGB.color,
            dangerBg: dangerRGB.color(opacity: dangerAlpha),
            bgRGB: bgRGB,
            surfaceRGB: surfaceRGB,
            accentRGB: accentRGB,
            accentTextRGB: accentTextRGB,
            onAccentRGB: onAccentRGB
        )
    }
}
