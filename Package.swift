// swift-tools-version:5.9
// Used for `swift test` and for opening the project in Xcode.
// The app itself is built by ./build.sh, which calls swiftc directly.
import PackageDescription

let package = Package(
    name: "VoiceTyping",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "VoiceTyping",
            path: "Sources/VoiceTyping"
        ),
        .testTarget(
            name: "VoiceTypingTests",
            dependencies: ["VoiceTyping"],
            path: "Tests/VoiceTypingTests"
        )
    ]
)
