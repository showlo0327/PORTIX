import AppKit

enum TerminalTheme {
    static let regularFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    static let boldFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold)
    static let lineHeight: CGFloat = 18

    static let workspaceBackground = dynamic(
        light: 0xEFEFF2,
        dark: 0x1C1D21,
        lightHighContrast: 0xE4E4E8,
        darkHighContrast: 0x17181C
    )
    static let background = dynamic(
        light: 0xFFFFFF,
        dark: 0x0C0F14,
        lightHighContrast: 0xFFFFFF,
        darkHighContrast: 0x07090D
    )
    static let canvasBorder = dynamic(
        light: 0xD4D4DA,
        dark: 0x40434B,
        lightHighContrast: 0xA4A4AC,
        darkHighContrast: 0x737985
    )
    static let cursorFocused = dynamic(
        light: 0x0A66D8,
        dark: 0x58A6FF,
        lightHighContrast: 0x0645A5,
        darkHighContrast: 0xA5D6FF
    )
    static let cursorText = dynamic(
        light: 0xFFFFFF,
        dark: 0x0C0F14,
        lightHighContrast: 0xFFFFFF,
        darkHighContrast: 0x07090D
    )
    static let cursorInactive = dynamic(
        light: 0x9AA1AB,
        dark: 0x68717D,
        lightHighContrast: 0x6B7280,
        darkHighContrast: 0x8A94A1
    )
    static let foreground = dynamic(light: 0x202327, dark: 0xE6E8EB, lightHighContrast: 0x111315, darkHighContrast: 0xFFFFFF)
    static let muted = dynamic(light: 0x6B7280, dark: 0x8B949E, lightHighContrast: 0x4B5563, darkHighContrast: 0xAEB7C0)

    static func ansi(_ color: TerminalColor) -> NSColor {
        if case .rgb(let red, let green, let blue) = color {
            return NSColor(
                srgbRed: CGFloat(red) / 255,
                green: CGFloat(green) / 255,
                blue: CGFloat(blue) / 255,
                alpha: 1
            )
        }
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            return ansiColor(color, dark: dark, contrast: contrast)
        }
    }

    private static func ansiColor(
        _ color: TerminalColor,
        dark: Bool,
        contrast: Bool
    ) -> NSColor {
        if contrast {
            return highContrastANSI(color, dark: dark)
        }
        if dark {
            switch color {
            case .black: return fixed(0x484F58)
            case .red: return fixed(0xFF7B72)
            case .green: return fixed(0x3FB950)
            case .yellow: return fixed(0xD29922)
            case .blue: return fixed(0x58A6FF)
            case .magenta: return fixed(0xBC8CFF)
            case .cyan: return fixed(0x39C5CF)
            case .white: return fixed(0xB1BAC4)
            case .brightBlack: return fixed(0x6E7681)
            case .brightRed: return fixed(0xFFA198)
            case .brightGreen: return fixed(0x56D364)
            case .brightYellow: return fixed(0xE3B341)
            case .brightBlue: return fixed(0x79C0FF)
            case .brightMagenta: return fixed(0xD2A8FF)
            case .brightCyan: return fixed(0x56D4DD)
            case .brightWhite: return fixed(0xF0F6FC)
            case .rgb: return foreground
            }
        }
        switch color {
        case .black: return fixed(0x24292F)
        case .red: return fixed(0xCF222E)
        case .green: return fixed(0x116329)
        case .yellow: return fixed(0x7D4E00)
        case .blue: return fixed(0x0969DA)
        case .magenta: return fixed(0x8250DF)
        case .cyan: return fixed(0x0E7490)
        case .white: return fixed(0x6E7781)
        case .brightBlack: return fixed(0x4B5563)
        case .brightRed: return fixed(0xB42318)
        case .brightGreen: return fixed(0x0B6B2F)
        case .brightYellow: return fixed(0x7A4B00)
        case .brightBlue: return fixed(0x0550AE)
        case .brightMagenta: return fixed(0x6639BA)
        case .brightCyan: return fixed(0x0B6270)
        case .brightWhite: return fixed(0x374151)
        case .rgb: return foreground
        }
    }

    private static func highContrastANSI(_ color: TerminalColor, dark: Bool) -> NSColor {
        if dark {
            switch color {
            case .black: return fixed(0x6E7681)
            case .red: return fixed(0xFFB4AC)
            case .green: return fixed(0x7EE787)
            case .yellow: return fixed(0xF2CC60)
            case .blue: return fixed(0xA5D6FF)
            case .magenta: return fixed(0xE2C5FF)
            case .cyan: return fixed(0x8BE9F3)
            case .white: return fixed(0xD0D7DE)
            case .brightBlack: return fixed(0x9BA7B4)
            case .brightRed: return fixed(0xFFD0CB)
            case .brightGreen: return fixed(0xA4F3AC)
            case .brightYellow: return fixed(0xFFE08A)
            case .brightBlue: return fixed(0xC4E2FF)
            case .brightMagenta: return fixed(0xF0DBFF)
            case .brightCyan: return fixed(0xB5F4F8)
            case .brightWhite: return fixed(0xFFFFFF)
            case .rgb: return foreground
            }
        } else {
            switch color {
            case .black: return fixed(0x111827)
            case .red: return fixed(0x9F1C24)
            case .green: return fixed(0x0A5323)
            case .yellow: return fixed(0x5F3900)
            case .blue: return fixed(0x0645A5)
            case .magenta: return fixed(0x5B2BAA)
            case .cyan: return fixed(0x075663)
            case .white: return fixed(0x4B5563)
            case .brightBlack: return fixed(0x374151)
            case .brightRed: return fixed(0x7F141C)
            case .brightGreen: return fixed(0x06451D)
            case .brightYellow: return fixed(0x513000)
            case .brightBlue: return fixed(0x043B8C)
            case .brightMagenta: return fixed(0x4D2095)
            case .brightCyan: return fixed(0x064854)
            case .brightWhite: return fixed(0x1F2937)
            case .rgb: return foreground
            }
        }
    }

    private static func dynamic(
        light: UInt32,
        dark: UInt32,
        lightHighContrast: UInt32,
        darkHighContrast: UInt32
    ) -> NSColor {
        NSColor(name: nil) { appearance in
            let darkMode = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            switch (darkMode, contrast) {
            case (false, false): return fixed(light)
            case (true, false): return fixed(dark)
            case (false, true): return fixed(lightHighContrast)
            case (true, true): return fixed(darkHighContrast)
            }
        }
    }

    private static func fixed(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
