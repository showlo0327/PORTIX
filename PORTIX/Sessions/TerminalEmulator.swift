import AppKit
import Foundation

@MainActor
final class TerminalEmulator: ObservableObject {
    @Published private(set) var display = NSAttributedString(string: "")
    @Published private(set) var selectedRange = NSRange(location: 0, length: 0)
    @Published private(set) var scrollRevision = 0
    @Published private(set) var cursorSnapshot = TerminalCursorSnapshot.origin
    @Published private(set) var applicationCursorKeys = false
    @Published private(set) var isCursorVisible = true

    private let maxLines = 5_000
    private let maxColumns = 240
    private var lines: [[TerminalCell]] = [[]]
    private var cursorRow = 0
    private var cursorColumn = 0
    private var currentAttributes = TerminalAttributes()
    private var savedCursor = (row: 0, column: 0)
    private var parserState = ParserState.normal
    private var snapshotScheduled = false

    func feed(_ data: Data) {
        feedASCII(String(decoding: data, as: UTF8.self))
        scheduleSnapshot()
    }

    var screenText: String {
        lines
            .map { line in String(line.map(\.character)) }
            .joined(separator: "\n")
    }

    func clear() {
        lines = [[]]
        cursorRow = 0
        cursorColumn = 0
        parserState = .normal
        currentAttributes = TerminalAttributes()
        savedCursor = (0, 0)
        selectedRange = NSRange(location: 0, length: 0)
        rebuildDisplay(force: true)
        scrollRevision += 1
    }

    func copyAllToPasteboard() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(display.string, forType: .string)
    }

    @discardableResult
    func findNext(query: String, backwards: Bool = false) -> Bool {
        guard !query.isEmpty else { return false }
        let text = display.string as NSString
        guard text.length > 0 else { return false }

        var found = NSRange(location: NSNotFound, length: 0)
        if backwards {
            let start = max(0, selectedRange.location)
            if start > 0 {
                found = text.range(
                    of: query,
                    options: [.caseInsensitive, .backwards],
                    range: NSRange(location: 0, length: start)
                )
            }
            if found.location == NSNotFound {
                found = text.range(
                    of: query,
                    options: [.caseInsensitive, .backwards],
                    range: NSRange(location: 0, length: text.length)
                )
            }
        } else {
            let start = min(text.length, selectedRange.location + selectedRange.length)
            if start < text.length {
                found = text.range(
                    of: query,
                    options: [.caseInsensitive],
                    range: NSRange(location: start, length: text.length - start)
                )
            }
            if found.location == NSNotFound {
                found = text.range(
                    of: query,
                    options: [.caseInsensitive],
                    range: NSRange(location: 0, length: text.length)
                )
            }
        }

        guard found.location != NSNotFound else { return false }
        selectedRange = found
        scrollRevision += 1
        return true
    }

    private func feedASCII(_ text: String) {
        // Swift treats CRLF as one grapheme cluster. Collapse any run of CRs
        // immediately before LF so shells emitting CR-CR-LF cannot leave a
        // newly-created CRLF cluster to be stored as printable content.
        let normalized = text.replacingOccurrences(
            of: "\r+\n",
            with: "\n",
            options: .regularExpression
        )
        for character in normalized {
            switch parserState {
            case .normal:
                if character == "\u{1B}" {
                    parserState = .escape
                } else {
                    handleNormal(character)
                }
            case .escape:
                handleEscape(character)
            case .csi(let parameters):
                if let scalar = character.unicodeScalars.first,
                   (0x40...0x7E).contains(scalar.value) {
                    handleCSI(parameters: parameters, final: character)
                    parserState = .normal
                } else {
                    parserState = .csi(parameters + String(character))
                }
            case .osc:
                if character == "\u{07}" {
                    parserState = .normal
                } else if character == "\u{1B}" {
                    parserState = .oscEscape
                }
            case .oscEscape:
                parserState = character == "\\" ? .normal : .osc
            case .charset:
                parserState = .normal
            }
        }
    }

    private func handleNormal(_ character: Character) {
        switch character {
        case "\r":
            cursorColumn = 0
        case "\n":
            lineFeed()
        case "\u{08}":
            cursorColumn = max(0, cursorColumn - 1)
        case "\t":
            cursorColumn = min(maxColumns - 1, ((cursorColumn / 8) + 1) * 8)
            ensureColumns()
        case "\u{0C}":
            clearScreen(mode: 2)
        default:
            put(character)
        }
    }

    private func handleEscape(_ character: Character) {
        switch character {
        case "[":
            parserState = .csi("")
        case "]":
            parserState = .osc
        case "(", ")", "*", "+":
            parserState = .charset
        case "7":
            savedCursor = (cursorRow, cursorColumn)
            parserState = .normal
        case "8":
            cursorRow = min(savedCursor.row, max(0, lines.count - 1))
            cursorColumn = savedCursor.column
            parserState = .normal
        case "c":
            applicationCursorKeys = false
            isCursorVisible = true
            clear()
            parserState = .normal
        case "D":
            lineFeed()
            parserState = .normal
        case "E":
            cursorColumn = 0
            lineFeed()
            parserState = .normal
        case "M":
            cursorRow = max(0, cursorRow - 1)
            parserState = .normal
        default:
            parserState = .normal
        }
    }

    private func handleCSI(parameters: String, final: Character) {
        let isPrivate = parameters.hasPrefix("?")
        let clean = parameters.trimmingCharacters(in: CharacterSet(charactersIn: "?>=!"))
        let values = clean
            .split(separator: ";", omittingEmptySubsequences: false)
            .map { Int($0) }

        switch final {
        case "m":
            applySGR(values.map { $0 ?? 0 })
        case "A":
            cursorRow = max(0, cursorRow - max(1, values.first.flatMap { $0 } ?? 1))
        case "B":
            cursorRow += max(1, values.first.flatMap { $0 } ?? 1)
            ensureRow()
        case "C":
            cursorColumn = min(maxColumns - 1, cursorColumn + max(1, values.first.flatMap { $0 } ?? 1))
            ensureColumns()
        case "D":
            cursorColumn = max(0, cursorColumn - max(1, values.first.flatMap { $0 } ?? 1))
        case "E":
            cursorRow += max(1, values.first.flatMap { $0 } ?? 1)
            cursorColumn = 0
            ensureRow()
        case "F":
            cursorRow = max(0, cursorRow - max(1, values.first.flatMap { $0 } ?? 1))
            cursorColumn = 0
        case "G":
            cursorColumn = max(0, min(maxColumns - 1, (values.first.flatMap { $0 } ?? 1) - 1))
            ensureColumns()
        case "d":
            cursorRow = max(0, (values.first.flatMap { $0 } ?? 1) - 1)
            ensureRow()
        case "H", "f":
            cursorRow = max(0, (values.first.flatMap { $0 } ?? 1) - 1)
            cursorColumn = max(0, min(maxColumns - 1, (values.dropFirst().first.flatMap { $0 } ?? 1) - 1))
            ensureRow()
            ensureColumns()
        case "J":
            clearScreen(mode: values.first.flatMap { $0 } ?? 0)
        case "K":
            eraseLine(mode: values.first.flatMap { $0 } ?? 0)
        case "s":
            savedCursor = (cursorRow, cursorColumn)
        case "u":
            cursorRow = min(savedCursor.row, max(0, lines.count - 1))
            cursorColumn = savedCursor.column
        case "h", "l":
            if isPrivate {
                let modes = values.compactMap { $0 }
                let enabled = final == "h"
                if modes.contains(1) {
                    applicationCursorKeys = enabled
                }
                if modes.contains(25) {
                    isCursorVisible = enabled
                }
            }
        default:
            break
        }
    }

    private func applySGR(_ values: [Int]) {
        guard !values.isEmpty else {
            currentAttributes = TerminalAttributes()
            return
        }
        var index = 0
        while index < values.count {
            let value = values[index]
            switch value {
            case 0:
                currentAttributes = TerminalAttributes()
            case 1:
                currentAttributes.bold = true
            case 4:
                currentAttributes.underline = true
            case 7:
                currentAttributes.inverse = true
            case 22:
                currentAttributes.bold = false
            case 24:
                currentAttributes.underline = false
            case 27:
                currentAttributes.inverse = false
            case 30...37:
                currentAttributes.foreground = TerminalColor(rawValue: value - 30)
            case 39:
                currentAttributes.foreground = nil
            case 40...47:
                currentAttributes.background = TerminalColor(rawValue: value - 40)
            case 49:
                currentAttributes.background = nil
            case 90...97:
                currentAttributes.foreground = TerminalColor(rawValue: value - 82)
            case 100...107:
                currentAttributes.background = TerminalColor(rawValue: value - 92)
            case 38 where index + 2 < values.count && values[index + 1] == 5:
                currentAttributes.foreground = .indexed(
                    UInt8(clamping: values[index + 2])
                )
                index += 2
            case 38 where index + 4 < values.count && values[index + 1] == 2:
                currentAttributes.foreground = .rgb(
                    UInt8(clamping: values[index + 2]),
                    UInt8(clamping: values[index + 3]),
                    UInt8(clamping: values[index + 4])
                )
                index += 4
            case 48 where index + 2 < values.count && values[index + 1] == 5:
                currentAttributes.background = .indexed(
                    UInt8(clamping: values[index + 2])
                )
                index += 2
            case 48 where index + 4 < values.count && values[index + 1] == 2:
                currentAttributes.background = .rgb(
                    UInt8(clamping: values[index + 2]),
                    UInt8(clamping: values[index + 3]),
                    UInt8(clamping: values[index + 4])
                )
                index += 4
            default:
                break
            }
            index += 1
        }
    }

    private func put(_ character: Character) {
        if cursorColumn >= maxColumns {
            cursorColumn = 0
            lineFeed()
        }
        ensureRow()
        ensureColumns()
        if cursorColumn < lines[cursorRow].count {
            lines[cursorRow][cursorColumn] = TerminalCell(
                character: character,
                attributes: currentAttributes
            )
        } else {
            lines[cursorRow].append(
                TerminalCell(character: character, attributes: currentAttributes)
            )
        }
        cursorColumn += 1
    }

    private func lineFeed() {
        cursorRow += 1
        cursorColumn = 0
        ensureRow()
    }

    private func ensureRow() {
        while lines.count <= cursorRow {
            lines.append([])
        }
        if lines.count > maxLines {
            let removeCount = lines.count - maxLines
            lines.removeFirst(removeCount)
            cursorRow = max(0, cursorRow - removeCount)
        }
    }

    private func ensureColumns() {
        guard cursorRow < lines.count else { return }
        while lines[cursorRow].count < cursorColumn {
            lines[cursorRow].append(
                TerminalCell(
                    character: " ",
                    attributes: TerminalAttributes()
                )
            )
        }
    }

    private func clearScreen(mode: Int) {
        switch mode {
        case 2, 3:
            lines = [[]]
            cursorRow = 0
            cursorColumn = 0
        case 0:
            if cursorRow < lines.count {
                lines[cursorRow] = Array(lines[cursorRow].prefix(cursorColumn))
            }
            if lines.count > cursorRow + 1 {
                lines.removeSubrange((cursorRow + 1)..<lines.count)
            }
        case 1:
            if cursorRow < lines.count {
                for column in 0..<min(cursorColumn + 1, lines[cursorRow].count) {
                    lines[cursorRow][column] = TerminalCell(character: " ", attributes: TerminalAttributes())
                }
            }
        default:
            break
        }
    }

    private func eraseLine(mode: Int) {
        guard cursorRow < lines.count else { return }
        switch mode {
        case 0:
            if cursorColumn < lines[cursorRow].count {
                lines[cursorRow].removeSubrange(cursorColumn..<lines[cursorRow].count)
            }
        case 1:
            for column in 0..<min(cursorColumn + 1, lines[cursorRow].count) {
                lines[cursorRow][column] = TerminalCell(character: " ", attributes: TerminalAttributes())
            }
        case 2:
            lines[cursorRow].removeAll()
        default:
            break
        }
    }

    private func scheduleSnapshot() {
        guard !snapshotScheduled else { return }
        snapshotScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.rebuildDisplay(force: false)
        }
    }

    private func rebuildDisplay(force: Bool) {
        snapshotScheduled = false
        display = makeAttributedTranscript()
        if force {
            selectedRange = NSRange(location: display.length, length: 0)
        }
        cursorSnapshot = makeCursorSnapshot()
    }

    private func makeCursorSnapshot() -> TerminalCursorSnapshot {
        let row = min(max(0, cursorRow), max(0, lines.count - 1))
        var offset = 0
        if row > 0 {
            for index in 0..<row {
                let text = String(lines[index].map(\.character))
                offset += text.utf16.count + 1
            }
        }
        let prefixCount = min(max(0, cursorColumn), lines[row].count)
        let prefix = String(lines[row].prefix(prefixCount).map(\.character))
        return TerminalCursorSnapshot(
            lineIndex: row,
            column: prefixCount,
            utf16Offset: offset + prefix.utf16.count
        )
    }

    private func makeAttributedTranscript() -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = TerminalTheme.lineHeight
        paragraph.maximumLineHeight = TerminalTheme.lineHeight
        paragraph.lineBreakMode = .byClipping
        let result = NSMutableAttributedString()

        for (lineIndex, line) in lines.enumerated() {
            var column = 0
            while column < line.count {
                let attributes = line[column].attributes
                var end = column + 1
                while end < line.count, line[end].attributes == attributes {
                    end += 1
                }
                let string = String(line[column..<end].map(\.character))
                result.append(NSAttributedString(
                    string: string,
                    attributes: nsAttributes(for: attributes, paragraph: paragraph)
                ))
                column = end
            }
            if lineIndex < lines.count - 1 {
                result.append(NSAttributedString(
                    string: "\n",
                    attributes: [
                        .font: TerminalTheme.regularFont,
                        .foregroundColor: TerminalTheme.foreground,
                        .paragraphStyle: paragraph
                    ]
                ))
            }
        }
        return result
    }

    private func nsAttributes(
        for attributes: TerminalAttributes,
        paragraph: NSParagraphStyle
    ) -> [NSAttributedString.Key: Any] {
        let explicitForeground = attributes.foreground.map(TerminalTheme.ansi)
        let explicitBackground = attributes.background.map(TerminalTheme.ansi)
        var result: [NSAttributedString.Key: Any] = [
            .font: attributes.bold ? TerminalTheme.boldFont : TerminalTheme.regularFont,
            .foregroundColor: attributes.inverse
                ? (explicitBackground ?? TerminalTheme.background)
                : (explicitForeground ?? TerminalTheme.foreground),
            .paragraphStyle: paragraph
        ]
        if attributes.inverse {
            result[.backgroundColor] = explicitForeground ?? TerminalTheme.foreground
        } else if let explicitBackground {
            result[.backgroundColor] = explicitBackground
        }
        if attributes.underline {
            result[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        return result
    }

}

private enum ParserState {
    case normal
    case escape
    case csi(String)
    case osc
    case oscEscape
    case charset
}

enum TerminalColor: Equatable {
    case black
    case red
    case green
    case yellow
    case blue
    case magenta
    case cyan
    case white
    case brightBlack
    case brightRed
    case brightGreen
    case brightYellow
    case brightBlue
    case brightMagenta
    case brightCyan
    case brightWhite
    case indexed(UInt8)
    case rgb(UInt8, UInt8, UInt8)

    init?(rawValue: Int) {
        switch rawValue {
        case 0: self = .black
        case 1: self = .red
        case 2: self = .green
        case 3: self = .yellow
        case 4: self = .blue
        case 5: self = .magenta
        case 6: self = .cyan
        case 7: self = .white
        case 8: self = .brightBlack
        case 9: self = .brightRed
        case 10: self = .brightGreen
        case 11: self = .brightYellow
        case 12: self = .brightBlue
        case 13: self = .brightMagenta
        case 14: self = .brightCyan
        case 15: self = .brightWhite
        default: return nil
        }
    }

}

private struct TerminalAttributes: Equatable {
    var bold = false
    var underline = false
    var inverse = false
    var foreground: TerminalColor?
    var background: TerminalColor?
}

private struct TerminalCell: Equatable {
    var character: Character
    var attributes: TerminalAttributes
}
