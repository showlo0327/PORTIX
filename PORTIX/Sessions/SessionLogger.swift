import AppKit
import Foundation

enum LogFormat: String, CaseIterable, Identifiable {
    case txt = "TXT"
    case log = "LOG"
    case hex = "HEX"

    var id: String { rawValue }
    var fileExtension: String { rawValue.lowercased() }

    var explanation: String {
        switch self {
        case .txt:
            return "带毫秒时间戳和方向的可读文本，控制字符以转义形式保存"
        case .log:
            return "制表符分隔的结构化记录：时间、方向、HEX、文本"
        case .hex:
            return "按每次 RFCOMM 回调保存原始字节与 HEX Dump"
        }
    }
}

enum DataDirection: String {
    case rx = "RX"
    case tx = "TX"
}

final class SessionLogger: ObservableObject {
    @Published private(set) var isLogging = false
    @Published private(set) var isPaused = false
    @Published private(set) var currentFileURL: URL?
    @Published private(set) var writtenBytes: Int64 = 0
    @Published private(set) var recordCount: Int = 0
    @Published private(set) var lastError: String?

    var onLogStarted: ((URL, Date) -> Void)?

    private let queue = DispatchQueue(label: "com.portix.session-logger", qos: .utility)
    private let pauseLock = NSLock()
    private var pausedAtomically = false
    private var handle: FileHandle?
    private var startedAt: Date?
    private var format: LogFormat = .txt
    private var activeSecurityScopedURL: URL?
    private var formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return formatter
    }()

    @discardableResult
    func start(
        deviceName: String,
        deviceAddress: String,
        folder: URL,
        format: LogFormat
    ) -> URL? {
        var resultURL: URL?
        var resultError: String?

        queue.sync {
            guard handle == nil else {
                resultURL = currentFileURL
                return
            }
            do {
                let folderAccess = folder.startAccessingSecurityScopedResource()

                let date = Date()
                let fileURL = uniqueFileURL(
                    folder: folder,
                    deviceName: deviceName,
                    date: date,
                    format: format
                )
                FileManager.default.createFile(
                    atPath: fileURL.path,
                    contents: nil,
                    attributes: [.posixPermissions: 0o600]
                )
                let fileHandle = try FileHandle(forWritingTo: fileURL)
                do {
                    try fileHandle.write(contentsOf: header(
                        deviceName: deviceName,
                        deviceAddress: deviceAddress,
                        date: date,
                        format: format
                    ))
                } catch {
                    try? fileHandle.close()
                    throw error
                }

                handle = fileHandle
                startedAt = date
                self.format = format
                if folderAccess {
                    activeSecurityScopedURL = folder
                }
                setPausedAtomically(false)
                resultURL = fileURL
            } catch {
                if activeSecurityScopedURL != nil {
                    activeSecurityScopedURL?.stopAccessingSecurityScopedResource()
                    activeSecurityScopedURL = nil
                }
                resultError = error.localizedDescription
            }
        }

        if let resultURL {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isLogging = true
                self.isPaused = false
                self.currentFileURL = resultURL
                self.lastError = nil
                self.writtenBytes = 0
                self.recordCount = 0
                self.onLogStarted?(resultURL, self.startedAt ?? Date())
            }
        } else if let resultError {
            DispatchQueue.main.async { [weak self] in
                self?.lastError = "日志文件创建失败：\(resultError)"
            }
        }
        return resultURL
    }

    func append(direction: DataDirection, data: Data, timestamp: Date = Date()) {
        guard !data.isEmpty else { return }
        let record = LogRecord(direction: direction, data: data, timestamp: timestamp)
        queue.async { [weak self] in
            guard let self, let handle = self.handle else { return }
            guard !self.isPausedAtomically() else { return }
            do {
                let output = self.format(record)
                try handle.write(contentsOf: output)
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.writtenBytes += Int64(output.count)
                    self.recordCount += 1
                }
            } catch {
                try? handle.close()
                self.handle = nil
                self.startedAt = nil
                self.activeSecurityScopedURL?.stopAccessingSecurityScopedResource()
                self.activeSecurityScopedURL = nil
                DispatchQueue.main.async { [weak self] in
                    self?.isLogging = false
                    self?.isPaused = false
                    self?.lastError = "日志写入失败，已停止记录：\(error.localizedDescription)"
                }
            }
        }
    }

    func pause() {
        setPausedAtomically(true)
        DispatchQueue.main.async { [weak self] in self?.isPaused = true }
    }

    func resume() {
        setPausedAtomically(false)
        DispatchQueue.main.async { [weak self] in self?.isPaused = false }
    }

    func togglePause() {
        if isPaused { resume() } else { pause() }
    }

    func stop() {
        var closingError: String?
        queue.sync {
            guard let handle else { return }
            do {
                try handle.synchronize()
                try handle.close()
            } catch {
                closingError = error.localizedDescription
            }
            self.handle = nil
            self.startedAt = nil
            activeSecurityScopedURL?.stopAccessingSecurityScopedResource()
            activeSecurityScopedURL = nil
            setPausedAtomically(false)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isLogging = false
            self.isPaused = false
            if let closingError {
                self.lastError = "关闭日志文件失败：\(closingError)"
            }
        }
    }

    private func setPausedAtomically(_ paused: Bool) {
        pauseLock.lock()
        pausedAtomically = paused
        pauseLock.unlock()
    }

    private func isPausedAtomically() -> Bool {
        pauseLock.lock()
        defer { pauseLock.unlock() }
        return pausedAtomically
    }

    private func uniqueFileURL(
        folder: URL,
        deviceName: String,
        date: Date,
        format: LogFormat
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
        var candidate = folder.appendingPathComponent("\(base).\(format.fileExtension)")
        var suffix = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(
                "\(base)_\(suffix).\(format.fileExtension)"
            )
            suffix += 1
        }
        return candidate
    }

    private func header(
        deviceName: String,
        deviceAddress: String,
        date: Date,
        format: LogFormat
    ) -> Data {
        let marker = format == .hex ? "# " : ""
        let lines = [
            "\(marker)PORTIX Session Log",
            "\(marker)Device: \(deviceName)",
            "\(marker)Address: \(deviceAddress)",
            "\(marker)Transport: Bluetooth Classic SPP / RFCOMM",
            "\(marker)Started: \(formatter.string(from: date))",
            "\(marker)Format: \(format.rawValue)",
            "\(marker)----------------------------------------"
        ]
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    private func format(_ record: LogRecord) -> Data {
        let time = formatter.string(from: record.timestamp)
        switch format {
        case .txt:
            let text = escapedText(record.data)
            return Data("[\(time)] \(record.direction.rawValue) \(record.data.count)B  \(text)\n".utf8)
        case .log:
            let hex = record.data.map { String(format: "%02X", $0) }.joined(separator: " ")
            let text = escapedText(record.data)
            return Data("\(time)\t\(record.direction.rawValue)\t\(record.data.count)\t\(hex)\t\(text)\n".utf8)
        case .hex:
            var lines = ["[\(time)] \(record.direction.rawValue) \(record.data.count) bytes"]
            let bytes = Array(record.data)
            var offset = 0
            while offset < bytes.count {
                let end = min(offset + 16, bytes.count)
                let slice = bytes[offset..<end]
                let hex = slice.map { String(format: "%02X", $0) }.joined(separator: " ")
                let paddedHex = hex.padding(toLength: 47, withPad: " ", startingAt: 0)
                let ascii = slice.map { byte -> String in
                    (0x20...0x7E).contains(byte) ? String(UnicodeScalar(byte)) : "."
                }.joined()
                lines.append(String(format: "%08X  ", offset) + "\(paddedHex)  |\(ascii)|")
                offset = end
            }
            return Data((lines.joined(separator: "\n") + "\n").utf8)
        }
    }

    private func escapedText(_ data: Data) -> String {
        var result = ""
        result.reserveCapacity(data.count + 16)
        for byte in data {
            switch byte {
            case 0x0A: result += "\\n"
            case 0x0D: result += "\\r"
            case 0x09: result += "\\t"
            case 0x1B: result += "\\e"
            case 0x20...0x7E:
                result.append(Character(UnicodeScalar(byte)))
            default:
                result += String(format: "\\x%02X", byte)
            }
        }
        return result
    }
}

private struct LogRecord {
    let direction: DataDirection
    let data: Data
    let timestamp: Date
}
