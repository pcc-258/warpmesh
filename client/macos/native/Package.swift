// swift-tools-version:5.9
import PackageDescription
import Foundation

let frameworkPath = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path + "/Frameworks"

let package = Package(
    name: "WarpMeshNative",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.2.0")
    ],
    targets: [
        .executableTarget(
            name: "WarpMesh",
            dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm")],
            path: "Sources/WarpMesh",
            swiftSettings: [.unsafeFlags(["-F", frameworkPath])],
            linkerSettings: [.unsafeFlags(["-F", frameworkPath, "-framework", "WebRTC", "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        )
    ]
)
