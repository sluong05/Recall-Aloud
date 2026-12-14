// swift-tools-version: 5.9
import PackageDescription

// sherpa-onnx 1.13.7 with the onnxruntime it was compiled for (1.28.x).
// We don't use the willwade/sherpa-onnx-spm package directly because, at 1.13.8, it
// - ships onnxruntime 1.24.4, so the app crashes as soon as a voice loads (needs API 28),
// - has two loose module.modulemap files that Xcode rejects ("Multiple commands produce"),
// - has a Swift wrapper that doesn't compile against its own headers.
// When updating, keep onnxruntime's minor version in step with what sherpa-onnx was built with.
let package = Package(
    name: "SherpaOnnx",
    platforms: [.iOS(.v15)],
    products: [.library(name: "SherpaOnnx", targets: ["SherpaOnnx"])],
    targets: [
        .binaryTarget(
            name: "sherpa-onnx",
            url: "https://github.com/willwade/sherpa-onnx-spm/releases/download/1.13.7/sherpa-onnx.xcframework.zip",
            checksum: "7b6f01a3bdb106a516befe368729d99729b99c9966f86bbd9ce76ef7b2e2fc3f"
        ),
        .binaryTarget(
            name: "onnxruntime",
            url: "https://github.com/csukuangfj/onnxruntime-libs/releases/download/v1.28.2/onnxruntime-ios-static-xcframework-1.28.2.xcframework.zip",
            checksum: "2c2299acbb461d26d4bac4bc85985d40e7c7177ed6072703ae0846d88b0b4599"
        ),
        .target(
            name: "SherpaOnnx",
            dependencies: ["sherpa-onnx", "onnxruntime"],
            linkerSettings: [.linkedLibrary("c++"), .linkedFramework("Accelerate")]
        ),
    ]
)
