import AppKit

enum TerminalTheme {
    static let regularFont = NSFont.monospacedSystemFont(
        ofSize: PortixTypography.terminalPointSize,
        weight: .regular
    )
    static let boldFont = NSFont.monospacedSystemFont(
        ofSize: PortixTypography.terminalPointSize,
        weight: .semibold
    )
    static let lineHeight: CGFloat = 18

    static let workspaceBackground = PortixColors.nsColor(.background)
    static let background = PortixColors.nsColor(.canvas)
    static let canvasBorder = PortixColors.nsColor(.border)
    static let cursorFocused = PortixColors.nsColor(.accentForeground)
    static let cursorText = PortixColors.nsColor(.onAccentForeground)
    static let cursorInactive = PortixColors.nsColor(.textSecondary)
    static let foreground = PortixColors.nsColor(.textPrimary)
    static let muted = PortixColors.nsColor(.textSecondary)

    static func ansi(_ color: TerminalColor) -> NSColor {
        switch color {
        case .rgb(let red, let green, let blue):
            return rgbColor(red, green, blue)
        case .indexed(let index):
            if let named = TerminalColor(rawValue: Int(index)) {
                return ansi(named)
            }
            return indexedColor(index)
        default:
            break
        }
        return NSColor(name: nil) { appearance in
            let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            return ansiColor(color, dark: dark, contrast: contrast)
        }
    }

    private static func rgbColor(_ red: UInt8, _ green: UInt8, _ blue: UInt8) -> NSColor {
        NSColor(
            srgbRed: CGFloat(red) / 255,
            green: CGFloat(green) / 255,
            blue: CGFloat(blue) / 255,
            alpha: 1
        )
    }

    private static func indexedColor(_ index: UInt8) -> NSColor {
        let value = Int(index)
        if value >= 232 {
            let level = UInt8(8 + (value - 232) * 10)
            return rgbColor(level, level, level)
        }

        let cubeLevels: [UInt8] = [0, 95, 135, 175, 215, 255]
        let offset = value - 16
        return rgbColor(
            cubeLevels[offset / 36],
            cubeLevels[(offset / 6) % 6],
            cubeLevels[offset % 6]
        )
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
            case .black: return fixed(0x7C8782)
            case .red: return fixed(0xFF7B7B)
            case .green: return fixed(0x8FD14F)
            case .yellow: return fixed(0xE5B45C)
            case .blue: return fixed(0x6CB6FF)
            case .magenta: return fixed(0xD49BFF)
            case .cyan: return fixed(0x59D3D3)
            case .white: return fixed(0xD7DDD9)
            case .brightBlack: return fixed(0x8A9690)
            case .brightRed: return fixed(0xFF9D9D)
            case .brightGreen: return fixed(0xA3E635)
            case .brightYellow: return fixed(0xFFD166)
            case .brightBlue: return fixed(0x8CC8FF)
            case .brightMagenta: return fixed(0xE2B8FF)
            case .brightCyan: return fixed(0x7FE0D8)
            case .brightWhite: return fixed(0xFFFFFF)
            case .indexed(let index): return indexedColor(index)
            case .rgb: return foreground
            }
        }
        switch color {
        case .black: return fixed(0x1B221E)
        case .red: return fixed(0xB42318)
        case .green: return fixed(0x3F7D0A)
        case .yellow: return fixed(0x8A5600)
        case .blue: return fixed(0x0B65C2)
        case .magenta: return fixed(0x7D3CB5)
        case .cyan: return fixed(0x0B6B78)
        case .white: return fixed(0x66726C)
        case .brightBlack: return fixed(0x4B5650)
        case .brightRed: return fixed(0xB42318)
        case .brightGreen: return fixed(0x347300)
        case .brightYellow: return fixed(0x7D4E00)
        case .brightBlue: return fixed(0x0550AE)
        case .brightMagenta: return fixed(0x6639BA)
        case .brightCyan: return fixed(0x0B6270)
        case .brightWhite: return fixed(0x374151)
        case .indexed(let index): return indexedColor(index)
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
            case .indexed(let index): return indexedColor(index)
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
            case .indexed(let index): return indexedColor(index)
            case .rgb: return foreground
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
