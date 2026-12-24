// swift-tools-version: 5.9
import PackageDescription

// A voice that speaks on the phone itself: Kyutai Pocket TTS on sherpa-onnx (Apache-2.0, ONNX Runtime MIT).
let package = Package(
    name: "LocalVoice",
    platforms: [.iOS(.v17)],
    products: [.library(name: "LocalVoice", targets: ["LocalVoice"])],
    dependencies: [.package(url: "https://github.com/k2-fsa/sherpa-onnx", exact: "2.0.4")],
    targets: [
        .target(name: "LocalVoice", dependencies: [.product(name: "sherpa-onnx", package: "sherpa-onnx")]),
        .testTarget(name: "LocalVoiceTests", dependencies: ["LocalVoice"]),
    ]
)
