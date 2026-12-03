// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "term-remote",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .executable(name: "term-remote", targets: ["TermRemoteCLI"]),
        .library(name: "TermRemoteClient", targets: ["TermRemoteClient"]),
        .library(name: "TermRemoteMac", targets: ["TermRemoteMac"]),
        .library(name: "TermRemoteBridge", targets: ["TermRemoteBridge"]),
        .library(name: "TermRemoteCore", targets: ["TermRemoteCore"]),
        .library(name: "TermRemoteGhostty", targets: ["TermRemoteGhostty"])
    ],
    dependencies: [
        .package(path: "Vendor/CmuxAgentChat"),
        .package(path: "Vendor/CmuxTerminalReplay"),
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", from: "2.35.0"),
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.11.2")
    ],
    targets: [
        .binaryTarget(
            name: "GhosttyVt",
            url: "https://release.files.ghostty.org/libghostty-vt/1.0.2/ghostty-vt-1.0.2.xcframework.zip",
            checksum: "15477209ce86ad1c944f217e925c84acf796ecc51aba7a935aaa1a7769890bd6"
        ),
        .target(name: "TermRemoteGhostty", dependencies: ["GhosttyVt"]),
        .target(name: "TermRemoteCore", dependencies: [.product(name: "CmuxAgentChat", package: "CmuxAgentChat")]),
        .target(name: "CBridgeDiscovery"),
        .target(name: "TermRemoteBridge", dependencies: ["TermRemoteCore", "CBridgeDiscovery", .product(name: "SwiftTerm", package: "SwiftTerm"), .product(name: "CmuxTerminalReplay", package: "CmuxTerminalReplay"), .product(name: "NIOCore", package: "swift-nio"), .product(name: "NIOPosix", package: "swift-nio"), .product(name: "NIOHTTP1", package: "swift-nio"), .product(name: "NIOWebSocket", package: "swift-nio"), .product(name: "NIOSSL", package: "swift-nio-ssl")]),
        .target(name: "TermRemoteClient", dependencies: ["TermRemoteCore"]),
        .target(name: "TermRemoteMac", dependencies: ["TermRemoteCore", "TermRemoteClient", "TermRemoteBridge"]),
        .executableTarget(name: "TermRemoteCLI", dependencies: ["TermRemoteBridge", "TermRemoteMac", "TermRemoteClient"]),
        .testTarget(name: "TermRemoteTests", dependencies: ["TermRemoteCore", "TermRemoteBridge", "TermRemoteClient", "TermRemoteMac", "TermRemoteGhostty", .product(name: "CmuxTerminalReplay", package: "CmuxTerminalReplay")])
    ],
    swiftLanguageModes: [.v6]
)
