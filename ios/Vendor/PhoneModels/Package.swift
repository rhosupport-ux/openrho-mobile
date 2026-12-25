// swift-tools-version: 6.3
// Models that run on the phone itself. Names no app, holds no screens, knows no account: the app hands in the
// permission check, the tools, the folder for shared model files, and the answer to "may this tool run?".
import PackageDescription

let package = Package(
  name: "PhoneModels",
  platforms: [.iOS(.v18), .macOS(.v15)],
  products: [
    .library(name: "PhoneModels", targets: ["PhoneModels"]),
    // MCP servers by address, for apps that want them.
    .library(name: "PhoneConnectors", targets: ["PhoneConnectors"]),
    // Who has the floor in a call: Silero's voice detector and the rules around it.
    .library(name: "PhoneTurns", targets: ["PhoneTurns"]),
    // Finding, fetching, checking and deleting model files. No engine in it.
    .library(name: "PhoneLibrary", targets: ["PhoneLibrary"]),
    // Reading a mailbox from the phone and sorting it with the phone's model. No engine and no screen in it.
    .library(name: "PhoneMail", targets: ["PhoneMail"]),
    // Measuring only: the spike app and the Mac command use it, no app ships it.
    .library(name: "PhoneModelsBench", targets: ["PhoneModelsBench"]),
  ],
  dependencies: [
    .package(path: "../AnyLanguageModel", traits: ["Llama"]),
    .package(url: "https://github.com/modelcontextprotocol/swift-sdk", exact: "1.0.0"),
  ],
  targets: [
    .target(name: "PhoneModels", dependencies: [.product(name: "AnyLanguageModel", package: "AnyLanguageModel")]),
    .target(name: "PhoneConnectors", dependencies: ["PhoneModels", .product(name: "MCP", package: "swift-sdk")]),
    .target(name: "PhoneLibrary"),
    .target(name: "PhoneMail"),
    .target(name: "PhoneTurns", resources: [.copy("silero-vad.mlmodelc")]),
    .target(name: "PhoneModelsBench", dependencies: ["PhoneModels"], resources: [.copy("Fixtures/asks.json")]),
    .executableTarget(name: "phone-bench", dependencies: ["PhoneModelsBench", "PhoneConnectors"]),
    .testTarget(name: "PhoneMailTests", dependencies: ["PhoneMail"]),
    .testTarget(name: "PhoneLibraryTests", dependencies: ["PhoneLibrary"]),
    .testTarget(name: "PhoneModelsTests", dependencies: ["PhoneModels", "PhoneConnectors", "PhoneTurns"], resources: [.copy("Fixtures/voice.wav")]),
  ]
)
