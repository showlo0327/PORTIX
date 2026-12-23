import Foundation

enum RemoteConnectionProtocol: String, CaseIterable, Identifiable {
    case ssh = "SSH"
    case telnet = "Telnet"

    var id: String { rawValue }

    var defaultPort: Int {
        switch self {
        case .ssh: return 22
        case .telnet: return 23
        }
    }
}

struct RemoteConnectionDraft: Equatable {
    var selectedProtocol: RemoteConnectionProtocol = .ssh
    var host = ""
    var portText = "22"
    var username = ""
    var password = ""

    var trimmedHost: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var parsedPort: Int? {
        guard let value = Int(portText), (1...65_535).contains(value) else {
            return nil
        }
        return value
    }

    var isPortValid: Bool {
        parsedPort != nil
    }

    var canConnect: Bool {
        !trimmedHost.isEmpty && isPortValid
    }

    /// Updates the default port only when the protocol actually changes.
    /// View refreshes and manual port edits never call this mutating method.
    mutating func selectProtocol(_ newProtocol: RemoteConnectionProtocol) {
        guard selectedProtocol != newProtocol else { return }
        selectedProtocol = newProtocol
        portText = String(newProtocol.defaultPort)
    }
}
