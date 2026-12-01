// swift-tools-version:6.0
// SyphKit: Swift code shared by the iPhone app (ios/) and the Mac app (apple/macOS/).
//
// Both apps compile these sources straight into their own module (an Xcode synchronized folder), so
// nothing here needs `public`. This package exists so the shared code can be tested on its own:
//   swift test   (macOS)
import PackageDescription

let package = Package(
    name: "SyphKit",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "SyphKit", targets: ["SyphKit"])],
    targets: [
        .target(name: "SyphKit", path: "Sources/SyphKit"),
        .testTarget(
            name: "SyphKitTests",
            dependencies: ["SyphKit"],
            path: "Tests/SyphKitTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)
