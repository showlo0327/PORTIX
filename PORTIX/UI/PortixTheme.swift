import AppKit
import SwiftUI

enum PortixThemeMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// `nil` asks AppKit to keep following the current macOS appearance.
    var appearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum PortixColorToken: CaseIterable {
    case background
    case chrome
    case surface
    case canvas
    case border
    case elevatedBorder
    case textPrimary
    case textSecondary
    case accent
    case onAccent
    case accentForeground
    case onAccentForeground
    case activeBackground
    case warning
    case error
    case errorForeground
    case success

    var title: String {
        switch self {
        case .background: return "background"
        case .chrome: return "chrome"
        case .surface: return "surface"
        case .canvas: return "canvas"
        case .border: return "border"
        case .elevatedBorder: return "elevatedBorder"
        case .textPrimary: return "textPrimary"
        case .textSecondary: return "textSecondary"
        case .accent: return "accent"
        case .onAccent: return "onAccent"
        case .accentForeground: return "accentForeground"
        case .onAccentForeground: return "onAccentForeground"
        case .activeBackground: return "activeBackground"
        case .warning: return "warning"
        case .error: return "error"
        case .errorForeground: return "errorForeground"
        case .success: return "success"
        }
    }
}

/// Raw palette values are centralized here. Views consume `PortixColors` or a
/// component built from it, never individual color literals.
struct PortixPalette {
    let background: UInt32
    let chrome: UInt32
    let surface: UInt32
    let canvas: UInt32
    let border: UInt32
    let elevatedBorder: UInt32
    let textPrimary: UInt32
    let textSecondary: UInt32
    let accent: UInt32
    let onAccent: UInt32
    let accentForeground: UInt32
    let onAccentForeground: UInt32
    let activeBackground: UInt32
    let warning: UInt32
    let error: UInt32
    let errorForeground: UInt32
    let success: UInt32

    func hexValue(for token: PortixColorToken) -> UInt32 {
        switch token {
        case .background: return background
        case .chrome: return chrome
        case .surface: return surface
        case .canvas: return canvas
        case .border: return border
        case .elevatedBorder: return elevatedBorder
        case .textPrimary: return textPrimary
        case .textSecondary: return textSecondary
        case .accent: return accent
        case .onAccent: return onAccent
        case .accentForeground: return accentForeground
        case .onAccentForeground: return onAccentForeground
        case .activeBackground: return activeBackground
        case .warning: return warning
        case .error: return error
        case .errorForeground: return errorForeground
        case .success: return success
        }
    }

    func nsColor(_ token: PortixColorToken) -> NSColor {
        NSColor(portixHex: hexValue(for: token))
    }

    func color(_ token: PortixColorToken) -> Color {
        Color(nsColor: nsColor(token))
    }
}

extension PortixPalette {
    static let dark = PortixPalette(
        background: 0x0B0D0C,
        chrome: 0x101312,
        surface: 0x151918,
        canvas: 0x070908,
        border: 0x242A28,
        elevatedBorder: 0x33403A,
        textPrimary: 0xD7DDD9,
        textSecondary: 0x7C8782,
        accent: 0xA3E635,
        onAccent: 0x0B0D0C,
        accentForeground: 0xA3E635,
        onAccentForeground: 0x0B0D0C,
        activeBackground: 0x1B2A10,
        warning: 0xFFB020,
        error: 0xFF5D5D,
        errorForeground: 0xFF5D5D,
        success: 0xA3E635
    )

    static let light = PortixPalette(
        background: 0xEEF0EC,
        chrome: 0xF6F7F4,
        surface: 0xFFFFFF,
        canvas: 0xFCFDFB,
        border: 0xD6DBD4,
        elevatedBorder: 0xC5CDC4,
        textPrimary: 0x1B221E,
        textSecondary: 0x66726C,
        accent: 0xA3E635,
        onAccent: 0x0B0D0C,
        accentForeground: 0x347300,
        onAccentForeground: 0xFFFFFF,
        activeBackground: 0xE3F2C8,
        warning: 0x965500,
        error: 0xE03A3A,
        errorForeground: 0xB42318,
        success: 0x347300
    )

    static let darkHighContrast = PortixPalette(
        background: 0x050706,
        chrome: 0x090C0A,
        surface: 0x111612,
        canvas: 0x030504,
        border: 0x526157,
        elevatedBorder: 0x75877B,
        textPrimary: 0xFFFFFF,
        textSecondary: 0xBAC6BE,
        accent: 0xA3E635,
        onAccent: 0x050706,
        accentForeground: 0xB4F24B,
        onAccentForeground: 0x050706,
        activeBackground: 0x1C2D12,
        warning: 0xFFD166,
        error: 0xFF8E8E,
        errorForeground: 0xFFB3B3,
        success: 0xB4F24B
    )

    static let lightHighContrast = PortixPalette(
        background: 0xE2E6DF,
        chrome: 0xF1F3EF,
        surface: 0xFFFFFF,
        canvas: 0xFFFFFF,
        border: 0x7A887E,
        elevatedBorder: 0x56655B,
        textPrimary: 0x080C09,
        textSecondary: 0x34413A,
        accent: 0xA3E635,
        onAccent: 0x050705,
        accentForeground: 0x1F5600,
        onAccentForeground: 0xFFFFFF,
        activeBackground: 0xCDEBA0,
        warning: 0x7A4300,
        error: 0xB42318,
        errorForeground: 0x9F1C24,
        success: 0x1F5600
    )
}

enum PortixColors {
    static var background: Color { color(.background) }
    static var chrome: Color { color(.chrome) }
    static var surface: Color { color(.surface) }
    static var canvas: Color { color(.canvas) }
    static var border: Color { color(.border) }
    static var elevatedBorder: Color { color(.elevatedBorder) }
    static var textPrimary: Color { color(.textPrimary) }
    static var textSecondary: Color { color(.textSecondary) }
    static var accent: Color { color(.accent) }
    static var onAccent: Color { color(.onAccent) }
    static var accentForeground: Color { color(.accentForeground) }
    static var onAccentForeground: Color { color(.onAccentForeground) }
    static var activeBackground: Color { color(.activeBackground) }
    static var warning: Color { color(.warning) }
    static var error: Color { color(.error) }
    static var errorForeground: Color { color(.errorForeground) }
    static var success: Color { color(.success) }

    static func color(_ token: PortixColorToken) -> Color {
        Color(nsColor: nsColor(token))
    }

    static func nsColor(_ token: PortixColorToken) -> NSColor {
        NSColor(name: nil) { appearance in
            palette(for: appearance).nsColor(token)
        }
    }

    private static func palette(for appearance: NSAppearance) -> PortixPalette {
        switch appearance.name {
        case .accessibilityHighContrastDarkAqua:
            return .darkHighContrast
        case .accessibilityHighContrastAqua:
            return .lightHighContrast
        default:
            break
        }

        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let increasesContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        switch (isDark, increasesContrast) {
        case (true, true): return .darkHighContrast
        case (false, true): return .lightHighContrast
        case (true, false): return .dark
        case (false, false): return .light
        }
    }
}

enum PortixSpacing {
    static let x1: CGFloat = 4
    static let x2: CGFloat = 8
    static let x3: CGFloat = 12
    static let x4: CGFloat = 16
    static let x6: CGFloat = 24
}

enum PortixRadius {
    static let badge: CGFloat = 3
    static let logo: CGFloat = 4
    static let toolbarButton: CGFloat = 5
    static let control: CGFloat = 6
    static let popover: CGFloat = 8
}

enum PortixMetrics {
    static let topBarHeight: CGFloat = 48
    static let statusBarHeight: CGFloat = 28
    static let sidebarDefaultWidth: CGFloat = 272
    static let sidebarMinWidth: CGFloat = 240
    static let sidebarMaxWidth: CGFloat = 320
    static let tabBarHeight: CGFloat = 38
    static let terminalToolbarHeight: CGFloat = 45
    static let deviceRowHeight: CGFloat = 48
    static let primaryButtonHeight: CGFloat = 36
    static let searchFieldHeight: CGFloat = 32
    static let toolbarButtonHeight: CGFloat = 28
    static let protocolBadgeHeight: CGFloat = 17
    static let statusDotSize: CGFloat = 7
    static let primaryButtonHorizontalPadding: CGFloat = 14
    static let toolbarButtonHorizontalPadding: CGFloat = 11
    static let topBarHorizontalPadding: CGFloat = 12
    static let windowControlsClearance: CGFloat = 76
    static let sidebarResizeHitWidth: CGFloat = 8
}

enum PortixIconSize {
    static let compact: CGFloat = 12
    static let regular: CGFloat = 13
    static let emphasized: CGFloat = 15
    static let action: CGFloat = 16
}

/// Uses system UI fonts and SF Mono only. No external font bundle is required.
enum PortixTypography {
    static let brandTitle = Font.system(size: 14, weight: .semibold)
    static let brandMark = Font.system(size: 12, weight: .bold, design: .monospaced)
    static let brandSubtitle = Font.system(size: 10, weight: .regular)
    static let sheetTitle = Font.system(size: 17, weight: .semibold)
    static let primary = Font.system(size: 13, weight: .regular)
    static let primaryMedium = Font.system(size: 13, weight: .medium)
    static let primaryButton = Font.system(size: 13, weight: .semibold)
    static let toolbarButton = Font.system(size: 12, weight: .medium)
    static let status = Font.system(size: 11, weight: .regular)
    static let caption = Font.system(size: 11, weight: .regular)
    static let sectionHeader = Font.system(size: 11, weight: .medium)
    static let search = Font.system(size: 12, weight: .regular)
    static let pairingCode = Font.system(size: 28, weight: .semibold, design: .monospaced)
    static let monospacedUI = Font.system(size: 13, weight: .regular, design: .monospaced)
    static let monospacedMetadata = Font.system(size: 11, weight: .regular, design: .monospaced)
    static let monospacedCounter = Font.system(size: 11, weight: .medium, design: .monospaced)
    static let protocolBadge = Font.system(size: 9.5, weight: .bold, design: .monospaced)

    static let terminalPointSize: CGFloat = 13
}

private extension NSColor {
    convenience init(portixHex hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

#if DEBUG
private struct PortixPalettePreview: View {
    let palette: PortixPalette

    private let columns = [
        GridItem(.adaptive(minimum: 190), spacing: 12)
    ]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
            ForEach(PortixColorToken.allCases, id: \.self) { token in
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(palette.color(token))
                        .frame(width: 36, height: 36)
                        .overlay {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(palette.color(.elevatedBorder), lineWidth: 1)
                        }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(token.title)
                            .font(PortixTypography.status.weight(.medium))
                            .foregroundStyle(palette.color(.textPrimary))
                        Text(String(format: "#%06X", palette.hexValue(for: token)))
                            .font(PortixTypography.monospacedMetadata)
                            .foregroundStyle(palette.color(.textSecondary))
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    palette.color(.surface),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
            }
        }
        .padding(20)
        .frame(width: 660)
        .background(palette.color(.background))
    }
}

#Preview("主题色 · 深色") {
    PortixPalettePreview(palette: .dark)
}

#Preview("主题色 · 浅色") {
    PortixPalettePreview(palette: .light)
}

#Preview("主题色 · 深色高对比度") {
    PortixPalettePreview(palette: .darkHighContrast)
}

#Preview("主题色 · 浅色高对比度") {
    PortixPalettePreview(palette: .lightHighContrast)
}
#endif
