// swift-tools-version: 6.0
import PackageDescription

// The app's own file (a link to OpenCode/Server/RelayGreeting.swift), tried in a simulator against a real gate.
let package = Package(
  name: "RelayGreeting", platforms: [.iOS(.v18)],
  products: [.library(name: "RelayGreeting", targets: ["RelayGreeting"])],
  targets: [.target(name: "RelayGreeting"), .testTarget(name: "RelayGreetingTests", dependencies: ["RelayGreeting"])],
  swiftLanguageModes: [.v5]
)
