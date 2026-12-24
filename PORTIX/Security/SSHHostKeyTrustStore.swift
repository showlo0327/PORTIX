import Foundation

struct TrustedSSHHostKeyRecord: Codable, Equatable {
    let algorithm: String
    let fingerprint: String
    let trustedAt: Date
}

struct SSHHostKeyTrustStore {
    private struct Snapshot: Codable {
        var version: Int
        var keys: [String: TrustedSSHHostKeyRecord]
    }

    let fileURL: URL

    init(fileURL: URL = SSHHostKeyTrustStore.defaultFileURL()) {
        self.fileURL = fileURL
    }

    func record(host: String, port: Int) -> TrustedSSHHostKeyRecord? {
        guard let snapshot = try? loadSnapshot() else {
            return nil
        }
        return snapshot.keys[key(host: host, port: port)]
    }

    func save(
        host: String,
        port: Int,
        algorithm: String,
        fingerprint: String,
        trustedAt: Date = Date()
    ) throws {
        var snapshot = (try? loadSnapshot()) ?? Snapshot(version: 1, keys: [:])
        snapshot.version = 1
        snapshot.keys[key(host: host, port: port)] = TrustedSSHHostKeyRecord(
            algorithm: algorithm,
            fingerprint: fingerprint,
            trustedAt: trustedAt
        )
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: fileURL.path
        )
    }

    private func loadSnapshot() throws -> Snapshot {
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(Snapshot.self, from: data)
    }

    private func key(host: String, port: Int) -> String {
        "\(host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())|\(port)"
    }

    private static func defaultFileURL() -> URL {
        let fileManager = FileManager.default
        let support = fileManager.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
        let folder = support.appendingPathComponent("PORTIX", isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("trusted_ssh_host_keys.json")
    }
}
