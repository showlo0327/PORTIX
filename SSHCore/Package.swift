// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SSHCore",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "PORTIXSSH", targets: ["PORTIXSSH"]),
        .executable(name: "portix-ssh-probe", targets: ["SSHProbe"])
    ],
    dependencies: [
        .package(url: "https://github.com/orlandos-nl/Citadel.git", from: "0.12.1"),
        .package(url: "https://github.com/Wellz26/swift-nio-ssh.git", "0.3.4" ..< "0.4.0"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", from: "3.12.3")
    ],
    targets: [
        .target(
            name: "PORTIXSSH",
            dependencies: [
                .product(name: "Citadel", package: "Citadel"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio")
            ]
        ),
        .executableTarget(
            name: "SSHProbe",
            dependencies: [
                "PORTIXSSH"
            ]
        ),
        .testTarget(
            name: "PORTIXSSHTests",
            dependencies: [
                "PORTIXSSH",
                .product(name: "Citadel", package: "Citadel"),
                .product(name: "NIOSSH", package: "swift-nio-ssh"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio")
            ]
        )
    ]
)
