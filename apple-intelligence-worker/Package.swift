// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "whimpr-apple-intelligence-worker",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "whimpr-apple-intelligence-worker",
            path: "Sources/whimpr-apple-intelligence-worker"
        )
    ]
)
