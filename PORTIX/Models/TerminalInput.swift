import Foundation

struct TerminalInputConfiguration: Equatable, Sendable {
    var returnSequence: Data
    var backspaceByte: UInt8

    static let console = TerminalInputConfiguration(
        returnSequence: Data([0x0D, 0x0A]),
        backspaceByte: 0x7F
    )

    /// SSH PTY input uses a single CR. Remote line discipline maps it to NL
    /// and produces the terminal echo/newline behavior itself.
    static let ssh = TerminalInputConfiguration(
        returnSequence: Data([0x0D]),
        backspaceByte: 0x7F
    )
}

enum TerminalArrowKey {
    case up
    case down
    case left
    case right
}

enum TerminalSpecialKey {
    case returnKey
    case tab
    case backspace
    case escape
    case arrow(TerminalArrowKey)
}

enum TerminalInputEncoder {
    static func bytes(
        for key: TerminalSpecialKey,
        configuration: TerminalInputConfiguration = .console,
        applicationCursorKeys: Bool = false
    ) -> Data {
        switch key {
        case .returnKey:
            return configuration.returnSequence
        case .tab:
            return Data([0x09])
        case .backspace:
            return Data([configuration.backspaceByte])
        case .escape:
            return Data([0x1B])
        case .arrow(let arrow):
            let prefix: [UInt8] = applicationCursorKeys ? [0x1B, 0x4F] : [0x1B, 0x5B]
            let suffix: UInt8
            switch arrow {
            case .up: suffix = 0x41
            case .down: suffix = 0x42
            case .right: suffix = 0x43
            case .left: suffix = 0x44
            }
            return Data(prefix + [suffix])
        }
    }

    static func controlByte(for character: Character) -> UInt8? {
        guard let scalar = String(character).lowercased().unicodeScalars.first else {
            return nil
        }
        switch scalar.value {
        case 0x61...0x7A:
            return UInt8(scalar.value - 0x60)
        case 0x5B:
            return 0x1B
        case 0x5C:
            return 0x1C
        case 0x5D:
            return 0x1D
        case 0x5E:
            return 0x1E
        case 0x5F:
            return 0x1F
        case 0x20:
            return 0x00
        default:
            return nil
        }
    }

    static func pastedBytes(
        from string: String,
        configuration: TerminalInputConfiguration = .console
    ) -> Data {
        let normalizedNewlines = string
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let crlf = String(decoding: configuration.returnSequence, as: UTF8.self)
        let normalized = normalizedNewlines.replacingOccurrences(of: "\n", with: crlf)
        return Data(normalized.utf8)
    }

    static func printableText(from eventText: String) -> String {
        let scalars = eventText.unicodeScalars.filter {
            $0.value >= 0x20 && $0.value != 0x7F
        }
        return String(String.UnicodeScalarView(scalars))
    }
}
