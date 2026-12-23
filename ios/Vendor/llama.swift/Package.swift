// swift-tools-version: 6.0
// mattt/llama.swift 3.2.0 (MIT), with one change: its engine file, llama.cpp b13368, also holds a part for the iPhone simulator.
// Upstream stopped shipping that part in August 2026; without it no app that links the engine builds for the simulator.
// The phone and Mac parts are the official ones, unchanged (sha256 00ecc2c0…40fef6); ours is `./build-xcframework.sh ios-sim` at the same tag.
import PackageDescription

let package = Package(
  name: "llama.swift",
  platforms: [.macOS("13.3"), .iOS("16.4")],
  products: [.library(name: "LlamaSwift", targets: ["LlamaSwift"])],
  targets: [
    .binaryTarget(name: "llama-cpp", path: "Frameworks/llama.xcframework"),
    .target(name: "LlamaSwift", dependencies: ["llama-cpp"], path: "Sources/LlamaSwift"),
  ]
)
