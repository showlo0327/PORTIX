import AppKit
import Foundation

/// Plain-text `.log` recorder.
///
/// The file contains only rendered screen output and keyboard input. Terminal
/// control sequences are interpreted before writing, so the file never contains
/// metadata, timestamps, direction markers, HEX or escaped `\\r\\n` text.
final class SessionLogger: ObservableObject {
    @Published private(set) var isLogging = false
    @Published private(set) var isPaused = false
    @Published private(set) var currentFileURL: URL?
    @Published private(set) var writtenBytes: Int64 = 0
    @Published private(set) var recordCount: Int = 0
    @Published private(set) var lastError: String?

    var onLogStarted: ((URL, Date) -> Void)?

    private let queue = DispatchQueue(label: "com.portix.session-logger", qos: .utility)
    private let stateLock = NSLock()

    private var handle: FileHandle?
    private var openFileURL: URL?
    private var openStartedAt: Date?
    private var activeSecurityScopedURL: URL?
    private var transcript = ScreenTextLog()
    private var writtenEventCount = 0
    private var lastWrittenByteCount = 0

    private var isActiveAtomically = false
    private var isPausedAtomically = false
    private var activeSessionID: UUID?

    @discardableResult
    func start(
        deviceName: String,
        deviceAddress: String,
        folder: URL
    ) -> URL? {
        var resultURL: URL?
        var startedAt = Date()
        var resultError: String?
        var created = false

        queue.sync {
            guard handle == nil else {
                resultURL = openFileURL
                startedAt = openStartedAt ?? Date()
                return
            }
            do {
                let folderAccess = folder.startAccessingSecurityScopedResource()
                let date = Date()
                let fileURL = uniqueFileURL(
                    folder: folder,
                    deviceName: deviceName,
                    date: date
                )
                guard FileManager.default.createFile(
                    atPath: fileURL.path,
                    contents: nil,
                    attributes: [.posixPermissions: 0o600]
                ) else {
                    if folderAccess {
                        folder.stopAccessingSecurityScopedResource()
                    }
                    throw CocoaError(.fileWriteUnknown, userInfo: [
                        NSFilePathErrorKey: fileURL.path
                    ])
                }

                do {
                    handle = try FileHandle(forWritingTo: fileURL)
                } catch {
                    try? FileManager.default.removeItem(at: fileURL)
                    if folderAccess {
                        folder.stopAccessingSecurityScopedResource()
                    }
                    throw error
                }

                openFileURL = fileURL
                openStartedAt = date
                activeSecurityScopedURL = folderAccess ? folder : nil
                transcript = ScreenTextLog()
                writtenEventCount = 0
                lastWrittenByteCount = 0
                resultURL = fileURL
                startedAt = date
                created = true
            } catch {
                resultError = error.localizedDescription
            }
        }

        if let resultURL {
            if created {
                let sessionID = UUID()
                stateLock.lock()
                isActiveAtomically = true
                isPausedAtomically = false
                activeSessionID = sessionID
                stateLock.unlock()

                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isCurrentSession(sessionID) else { return }
                    self.isLogging = true
                    self.isPaused = false
                    self.currentFileURL = resultURL
                    self.lastError = nil
                    self.writtenBytes = 0
                    self.recordCount = 0
                    self.onLogStarted?(resultURL, startedAt)
                }
            }
        } else if let resultError {
            DispatchQueue.main.async { [weak self] in
                self?.lastError = "日志文件创建失败：\(resultError)"
            }
        }
        return resultURL
    }

    /// Records keyboard input sent to the remote console.
    func recordInput(_ data: Data, timestamp: Date = Date()) {
        guard !data.isEmpty else { return }
        queue.async { [weak self] in
            self?.process(data, timestamp: timestamp, isInput: true)
        }
    }

    /// Records RFCOMM output after stripping/interpreting ANSI control sequences.
    func recordOutput(_ data: Data, timestamp: Date = Date()) {
        guard !data.isEmpty else { return }
        queue.async { [weak self] in
            self?.process(data, timestamp: timestamp, isInput: false)
        }
    }

    func pause() {
        stateLock.lock()
        isPausedAtomically = true
        stateLock.unlock()
        DispatchQueue.main.async { [weak self] in self?.isPaused = true }
    }

    func resume() {
        stateLock.lock()
        isPausedAtomically = false
        stateLock.unlock()
        DispatchQueue.main.async { [weak self] in self?.isPaused = false }
    }

    func togglePause() {
        if isPaused { resume() } else { pause() }
    }

    func stop() {
        var closingError: String?
        var finalBytes = 0
        var finalCount = 0

        queue.sync {
            stateLock.lock()
            let shouldFlush = isActiveAtomically && !isPausedAtomically
            isActiveAtomically = false
            isPausedAtomically = false
            activeSessionID = nil
            stateLock.unlock()

            if shouldFlush, let currentHandle = handle {
                do {
                    finalBytes = try transcript.finishWriting(to: currentHandle)
                    lastWrittenByteCount = finalBytes
                } catch {
                    closingError = error.localizedDescription
                }
            }

            if let currentHandle = handle {
                do {
                    try currentHandle.synchronize()
                    try currentHandle.close()
                } catch {
                    closingError = closingError ?? error.localizedDescription
                }
            }
            handle = nil
            openFileURL = nil
            openStartedAt = nil
            activeSecurityScopedURL?.stopAccessingSecurityScopedResource()
            activeSecurityScopedURL = nil
            finalBytes = lastWrittenByteCount
            finalCount = writtenEventCount
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isLogging = false
            self.isPaused = false
            self.writtenBytes = Int64(finalBytes)
            self.recordCount = finalCount
            if let closingError {
                self.lastError = "关闭日志文件失败：\(closingError)"
            }
        }
    }

    private func process(_ data: Data, timestamp: Date, isInput: Bool) {
        stateLock.lock()
        let allowed = isActiveAtomically && !isPausedAtomically
        let sessionID = activeSessionID
        stateLock.unlock()
        guard allowed, let sessionID, let currentHandle = handle else { return }

        do {
            let bytes: Int
            if isInput {
                bytes = try transcript.recordInput(
                    data,
                    timestamp: timestamp,
                    to: currentHandle
                )
            } else {
                bytes = try transcript.recordOutput(
                    data,
                    timestamp: timestamp,
                    to: currentHandle
                )
            }
            lastWrittenByteCount = bytes
            writtenEventCount += 1
            let eventCount = writtenEventCount

            DispatchQueue.main.async { [weak self] in
                guard let self, self.isCurrentSession(sessionID), self.isLogging else {
                    return
                }
                self.writtenBytes = Int64(bytes)
                self.recordCount = eventCount
                self.lastError = nil
            }
        } catch {
            fail(writing: error, sessionID: sessionID)
        }
    }

    private func fail(writing error: Error, sessionID: UUID) {
        if let currentHandle = handle {
            try? currentHandle.close()
        }
        handle = nil
        openFileURL = nil
        openStartedAt = nil
        activeSecurityScopedURL?.stopAccessingSecurityScopedResource()
        activeSecurityScopedURL = nil

        stateLock.lock()
        if activeSessionID == sessionID {
            isActiveAtomically = false
            isPausedAtomically = false
            activeSessionID = nil
        }
        stateLock.unlock()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isLogging = false
            self.isPaused = false
            self.lastError = "日志写入失败，已停止记录：\(error.localizedDescription)"
        }
    }

    private func isCurrentSession(_ sessionID: UUID) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return activeSessionID == sessionID
    }

    private func uniqueFileURL(
        folder: URL,
        deviceName: String,
        date: Date
    ) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        let safeName = deviceName
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = "\(safeName.isEmpty ? "Bluetooth" : safeName)_\(formatter.string(from: date))"
        var candidate = folder.appendingPathComponent("\(base).log")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base)_\(suffix).log")
            suffix += 1
        }
        return candidate
    }
}

private final class ScreenTextLog {
    private var currentLine: [Character] = []
    private var cursorColumn = 0
    private var committedByteOffset = 0
    private var outputParserState = TextParserState.normal
    private var inputParserState = InputParserState.normal
    private var inputLastWasCarriageReturn = false
    private var pendingEcho: [EchoUnit] = []
    private var pendingEchoTimestamp = Date.distantPast
    private var suppressEchoLineFeed = false

    func recordInput(
        _ data: Data,
        timestamp: Date,
        to handle: FileHandle
    ) throws -> Int {
        let text = String(decoding: data, as: UTF8.self)
        for character in text {
            if consumeInputEscape(character) {
                continue
            }

            if character == "\r\n" || character == "\n" || character == "\r" {
                if character == "\r" {
                    inputLastWasCarriageReturn = true
                } else if character == "\n" && inputLastWasCarriageReturn {
                    inputLastWasCarriageReturn = false
                    continue
                } else {
                    inputLastWasCarriageReturn = false
                }
                pendingEcho.append(.newline)
                pendingEchoTimestamp = timestamp
                try commitCurrentLine(to: handle)
                continue
            }

            inputLastWasCarriageReturn = false
            if isPrintable(character) {
                insert(character)
                pendingEcho.append(.character(character))
                pendingEchoTimestamp = timestamp
            }
        }
        return try writeCurrentLine(to: handle)
    }

    func recordOutput(
        _ data: Data,
        timestamp: Date,
        to handle: FileHandle
    ) throws -> Int {
        if !pendingEcho.isEmpty,
           timestamp.timeIntervalSince(pendingEchoTimestamp) > 2 {
            pendingEcho.removeAll()
            suppressEchoLineFeed = false
        }

        let text = String(decoding: data, as: UTF8.self)
        for character in text {
            if consumeEcho(character) {
                continue
            }
            try feedOutput(character, to: handle)
        }
        return try writeCurrentLine(to: handle)
    }

    func finishWriting(to handle: FileHandle) throws -> Int {
        try writeCurrentLine(to: handle)
    }

    private func consumeEcho(_ character: Character) -> Bool {
        if suppressEchoLineFeed {
            suppressEchoLineFeed = false
            if character == "\r\n" || character == "\n" {
                return true
            }
        }

        guard let expected = pendingEcho.first else { return false }
        switch expected {
        case .character(let value) where character == value:
            pendingEcho.removeFirst()
            return true
        case .newline where character == "\r\n" || character == "\n" || character == "\r":
            pendingEcho.removeFirst()
            if character == "\r" {
                suppressEchoLineFeed = true
            }
            return true
        default:
            pendingEcho.removeAll()
            return false
        }
    }

    private func consumeInputEscape(_ character: Character) -> Bool {
        switch inputParserState {
        case .normal:
            if character == "\u{1B}" {
                inputParserState = .escape
                return true
            }
            return false
        case .escape:
            if character == "[" {
                inputParserState = .csi
            } else if character == "]" {
                inputParserState = .osc
            } else {
                inputParserState = .normal
            }
            return true
        case .csi:
            if let scalar = character.unicodeScalars.first,
               (0x40...0x7E).contains(scalar.value) {
                inputParserState = .normal
            }
            return true
        case .osc:
            if character == "\u{07}" {
                inputParserState = .normal
            } else if character == "\u{1B}" {
                inputParserState = .oscEscape
            }
            return true
        case .oscEscape:
            inputParserState = character == "\\" ? .normal : .osc
            return true
        }
    }

    private func feedOutput(_ character: Character, to handle: FileHandle) throws {
        switch outputParserState {
        case .normal:
            if character == "\r\n" {
                try commitCurrentLine(to: handle)
            } else if character == "\u{1B}" {
                outputParserState = .escape
            } else if character == "\r" {
                cursorColumn = 0
            } else if character == "\n" {
                try commitCurrentLine(to: handle)
            } else if character == "\u{08}" || character == "\u{7F}" {
                cursorColumn = max(0, cursorColumn - 1)
            } else if character == "\t" {
                let nextStop = ((cursorColumn / 8) + 1) * 8
                while cursorColumn < nextStop {
                    insert(" ")
                }
            } else if isPrintable(character) {
                insert(character)
            }

        case .escape:
            switch character {
            case "[":
                outputParserState = .csi("")
            case "]":
                outputParserState = .osc
            case "(", ")", "*", "+":
                outputParserState = .charset
            default:
                outputParserState = .normal
            }

        case .csi(let parameters):
            if let scalar = character.unicodeScalars.first,
               (0x40...0x7E).contains(scalar.value) {
                handleCSI(parameters: parameters, final: character)
                outputParserState = .normal
            } else {
                outputParserState = .csi(parameters + String(character))
            }

        case .osc:
            if character == "\u{07}" {
                outputParserState = .normal
            } else if character == "\u{1B}" {
                outputParserState = .oscEscape
            }

        case .oscEscape:
            outputParserState = character == "\\" ? .normal : .osc

        case .charset:
            outputParserState = .normal
        }
    }

    private func handleCSI(parameters: String, final: Character) {
        let clean = parameters.trimmingCharacters(in: CharacterSet(charactersIn: "?>=!"))
        let values = clean
            .split(separator: ";", omittingEmptySubsequences: false)
            .map { Int($0) }
        let amount = max(1, values.first.flatMap { $0 } ?? 1)

        switch final {
        case "D":
            cursorColumn = max(0, cursorColumn - amount)
        case "C":
            cursorColumn += amount
        case "G":
            cursorColumn = max(0, (values.first.flatMap { $0 } ?? 1) - 1)
        case "K":
            let mode = values.first.flatMap { $0 } ?? 0
            switch mode {
            case 0:
                if cursorColumn < currentLine.count {
                    currentLine.removeSubrange(cursorColumn..<currentLine.count)
                }
            case 1:
                for index in 0..<min(cursorColumn + 1, currentLine.count) {
                    currentLine[index] = " "
                }
            case 2:
                currentLine.removeAll()
                cursorColumn = 0
            default:
                break
            }
        default:
            break
        }
    }

    private func insert(_ character: Character) {
        while currentLine.count < cursorColumn {
            currentLine.append(" ")
        }
        if cursorColumn < currentLine.count {
            currentLine[cursorColumn] = character
        } else {
            currentLine.append(character)
        }
        cursorColumn += 1
    }

    private func commitCurrentLine(to handle: FileHandle) throws {
        let data = Data((renderCurrentLine() + "\n").utf8)
        try handle.seek(toOffset: UInt64(committedByteOffset))
        try handle.write(contentsOf: data)
        committedByteOffset += data.count
        try handle.truncate(atOffset: UInt64(committedByteOffset))
        currentLine.removeAll(keepingCapacity: true)
        cursorColumn = 0
    }

    private func writeCurrentLine(to handle: FileHandle) throws -> Int {
        let data = Data(renderCurrentLine().utf8)
        try handle.seek(toOffset: UInt64(committedByteOffset))
        if !data.isEmpty {
            try handle.write(contentsOf: data)
        }
        let totalBytes = committedByteOffset + data.count
        try handle.truncate(atOffset: UInt64(totalBytes))
        try handle.synchronize()
        return totalBytes
    }

    private func renderCurrentLine() -> String {
        var text = String(currentLine)
        while text.last == " " {
            text.removeLast()
        }
        return text
    }

    private func isPrintable(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F
        }
    }
}

private enum EchoUnit {
    case character(Character)
    case newline
}

private enum InputParserState {
    case normal
    case escape
    case csi
    case osc
    case oscEscape
}

private enum TextParserState {
    case normal
    case escape
    case csi(String)
    case osc
    case oscEscape
    case charset
}
