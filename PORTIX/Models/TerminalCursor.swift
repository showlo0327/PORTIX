import Foundation

struct TerminalCursorSnapshot: Equatable {
    var lineIndex: Int
    var column: Int
    var utf16Offset: Int

    static let origin = TerminalCursorSnapshot(lineIndex: 0, column: 0, utf16Offset: 0)
}
