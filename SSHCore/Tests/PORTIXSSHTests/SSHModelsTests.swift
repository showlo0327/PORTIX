import XCTest
@testable import PORTIXSSH

final class SSHModelsTests: XCTestCase {
    func testConfigurationTrimsHostAndUsername() throws {
        let configuration = SSHConnectionConfiguration(
            host: "  192.0.2.10 ",
            port: 2222,
            username: " netadmin "
        )

        let validated = try configuration.validated()

        XCTAssertEqual(validated.host, "192.0.2.10")
        XCTAssertEqual(validated.port, 2222)
        XCTAssertEqual(validated.username, "netadmin")
    }

    func testConfigurationRejectsMissingHostUsernameAndInvalidPort() {
        XCTAssertThrowsError(
            try SSHConnectionConfiguration(host: " ", username: "admin").validated()
        )
        XCTAssertThrowsError(
            try SSHConnectionConfiguration(host: "192.0.2.10", username: "").validated()
        )
        XCTAssertThrowsError(
            try SSHConnectionConfiguration(
                host: "192.0.2.10",
                port: 65_536,
                username: "admin"
            ).validated()
        )
    }

    func testDefaultTerminalSizeIsSuitableForInteractiveShell() throws {
        let validated = try SSHConnectionConfiguration(
            host: "192.0.2.10",
            username: "admin"
        ).validated()

        XCTAssertEqual(validated.terminalSize.columns, 120)
        XCTAssertEqual(validated.terminalSize.rows, 40)
    }

    func testHostKeyRejectionHasRecognizableMessageAndFingerprint() {
        let key = SSHHostKey(
            algorithm: "ssh-rsa",
            openSSHPublicKey: "ssh-rsa AAAATEST",
            sha256Fingerprint: "SHA256:example"
        )
        let failure = SSHFailure.hostKeyRejected(key)

        XCTAssertTrue(failure.localizedDescription.contains("ssh-rsa"))
        XCTAssertTrue(failure.localizedDescription.contains("SHA256:example"))
    }
}
