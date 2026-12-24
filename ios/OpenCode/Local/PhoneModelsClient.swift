import ComposableArchitecture
import Foundation

/// The iPhone's own models, as the page "Models on this iPhone" sees them: what
/// can run here, how far each download is, and what Hugging Face has to offer.
///
/// The files themselves are fetched and kept by `PhoneLibrary`; this is the one
/// seam the page talks to, so the page never touches a file or the network.
nonisolated struct PhoneModelsClient: Sendable {
  /// Every model the catalog offers for this iPhone, with how it runs here.
  var catalog: @Sendable () async -> [PhoneModelOffer] = { [] }
  /// Each model's state as it changes, keyed by `PhoneModelCard.id`. The first
  /// value is the state as it is now, so a page opened again catches up; the
  /// stream ends when the page leaves.
  var states: @Sendable () -> AsyncStream<[String: PhoneModelState]> = { AsyncStream { $0.finish() } }
  /// Starts a download. Nil means it started; a failure means it did not, and
  /// is shown on the row. `allowMobile` is the person's one yes to mobile data.
  var load: @Sendable (PhoneModelCard, Bool) async -> PhoneModelFailure? = { _, _ in nil }
  var pause: @Sendable (String) async -> Void = { _ in }
  var resume: @Sendable (String) async -> Void = { _ in }
  var delete: @Sendable (String) async -> Void = { _ in }
  /// Space the downloaded models take on this iPhone.
  var usedBytes: @Sendable () async -> Int64 = { 0 }
  var search: @Sendable (String) async -> Result<[PhoneModelSearchHit], PhoneSearchFailure> = { _ in .success([]) }
  var details: @Sendable (PhoneModelHit) async -> Result<PhoneModelDetails, PhoneModelFailure> = { hit in
    .success(PhoneModelDetails(repo: hit.repo, isGated: hit.isGated, files: []))
  }
  var phoneMemory: @Sendable () async -> PhoneMemory = { PhoneMemory(freeBytes: 0, totalBytes: 0) }
  /// Apple's own model when this iPhone has it; nil when it does not.
  var appleOnDevice: @Sendable () async -> AppleOnDeviceModel? = { nil }
  var link: @Sendable () async -> PhoneLink = { .wifi }
  /// What Hugging Face says about the key saved on this iPhone. The key itself
  /// is the page's `@Shared(.huggingFaceAPIKey)`, kept by the app's Keychain
  /// helper, so the client reads it there rather than taking it as an argument.
  var keyCheck: @Sendable () async -> PhoneKeyCheck = { .noKey }
  /// The model the person picked to answer on this iPhone, by `PhoneModelCard.id`.
  var inUse: @Sendable () -> String? = { nil }
  var use: @Sendable (String?) async -> Void = { _ in }
}

nonisolated extension PhoneModelsClient: DependencyKey {
  /// TODO: join every member to `PhoneLibrary`, which fetches and keeps the
  /// files (the other worker's side of `PhoneLibraryAPI.swift`), including
  /// `keyCheck` and gated search reading `@Shared(.huggingFaceAPIKey)`. Until
  /// then the page says plainly that this iPhone cannot show its models yet,
  /// rather than failing on a promise it cannot keep.
  static let liveValue = Self(
    catalog: {
      AppLog.app.notice("Phone models: catalog asked before PhoneLibrary is joined")
      return []
    },
    states: {
      AsyncStream { continuation in
        continuation.yield([:])
        continuation.finish()
      }
    },
    load: { _, _ in .other("Couldn’t start this download. Try again.") },
    pause: { _ in },
    resume: { _ in },
    delete: { _ in },
    usedBytes: { 0 },
    search: { _ in .failure(.other("Couldn’t search Hugging Face. Try again.")) },
    details: { _ in .failure(.other("Couldn’t show this model’s files. Try again.")) },
    phoneMemory: { PhoneMemory(freeBytes: 0, totalBytes: 0) },
    appleOnDevice: { nil },
    link: { .wifi },
    keyCheck: { .other("Couldn’t check the key yet. Try again later.") },
    inUse: { nil },
    use: { _ in }
  )

  /// Believable data for previews and for looking at the page without a phone
  /// full of models: one downloading, one ready, one paused, and the rest.
  static let previewValue = Self(
    catalog: { PhoneModelsClient.previewCatalog },
    states: {
      AsyncStream { continuation in
        continuation.yield(PhoneModelsClient.previewStates)
        continuation.finish()
      }
    },
    load: { _, _ in nil },
    pause: { _ in },
    resume: { _ in },
    delete: { _ in },
    usedBytes: { 4_400_000_000 },
    search: { query in
      guard !query.isEmpty else { return .success([]) }
      return .success([
        PhoneModelSearchHit(
          hit: PhoneModelHit(repo: "unsloth/Qwen3.5-4B-GGUF", downloads: 41_200, isGated: false),
          verdict: .well, title: "Qwen3.5 4B"
        ),
        PhoneModelSearchHit(
          hit: PhoneModelHit(repo: "meta-llama/Llama-4-Scout-17B-GGUF", downloads: 8_900, isGated: true),
          verdict: .no, title: "Llama 4 Scout 17B"
        ),
      ])
    },
    details: { hit in
      let isLlama = hit.repo.contains("Llama")
      let files = isLlama
        ? [PhoneModelFile(name: "Llama-3.3-8B-Instruct-Q4_K_M.gguf", bytes: 4_900_000_000, shape: "Q4_K_M")]
        : [
            PhoneModelFile(name: "Qwen3.5-4B-Q4_K_M.gguf", bytes: 2_700_000_000, shape: "Q4_K_M"),
            PhoneModelFile(name: "Qwen3.5-4B-Q8_0.gguf", bytes: 4_300_000_000, shape: "Q8_0"),
          ]
      return .success(
        PhoneModelDetails(
          repo: hit.repo,
          isGated: hit.isGated,
          files: files,
          licence: isLlama ? "Llama" : "Apache-2.0",
          purpose: isLlama
            ? "Reads long notes and sums them up, if you don’t mind waiting."
            : "Writes and checks code on the phone."
        )
      )
    },
    phoneMemory: { PhoneMemory(freeBytes: 41_000_000_000, totalBytes: 128_000_000_000) },
    appleOnDevice: { AppleOnDeviceModel(name: "Apple Intelligence", isReady: true) },
    link: { .wifi },
    keyCheck: { .noKey },
    inUse: { PhoneModelsClient.previewCatalog[1].id },
    use: { _ in }
  )

  static let testValue = Self()
}

nonisolated extension PhoneModelsClient {
  /// The preview's models: the four groups, one row in each state.
  static let previewCatalog: [PhoneModelOffer] = [
    PhoneModelOffer(
      card: PhoneModelCard(
        name: "Qwen3.5 4B", maker: "Alibaba", country: "China", licence: "Apache-2.0",
        repo: "unsloth/Qwen3.5-4B-GGUF", commit: "9f2c1ab4c0d1e5f60718293a4b5c6d7e8f901234",
        file: "Qwen3.5-4B-Q4_K_M.gguf", bytes: 2_700_000_000,
        sha256: "6f1ed002ab5595859014ebf0951522d9b31f9c4a1d0e2c3b4a5968778695a4b3",
        usesTools: true
      ),
      verdict: .well, purpose: "Writes and checks code on the phone."
    ),
    PhoneModelOffer(
      card: PhoneModelCard(
        name: "Gemma 3 1B", maker: "Google", country: "United States", licence: "Gemma",
        repo: "google/gemma-3-1b-it-GGUF", commit: "0b1c2d3e4f5061728394a5b6c7d8e9f0a1b2c3d4",
        file: "gemma-3-1b-it-Q4_K_M.gguf", bytes: 800_000_000,
        sha256: "1a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f809",
        usesTools: false
      ),
      verdict: .well, purpose: "Answers short questions and tidies your writing."
    ),
    PhoneModelOffer(
      card: PhoneModelCard(
        name: "Llama 3.3 8B", maker: "Meta", country: "United States", licence: "Llama",
        repo: "bartowski/Llama-3.3-8B-Instruct-GGUF", commit: "5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f7081",
        file: "Llama-3.3-8B-Instruct-Q4_K_M.gguf", bytes: 4_900_000_000,
        sha256: "2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f8091a2b",
        usesTools: true
      ),
      verdict: .slowly, purpose: "Reads long notes and sums them up, if you don’t mind waiting."
    ),
    PhoneModelOffer(
      card: PhoneModelCard(
        name: "Mistral Small 3 24B", maker: "Mistral", country: "France", licence: "Apache-2.0",
        repo: "bartowski/Mistral-Small-3-24B-GGUF", commit: "c3d4e5f60718293a4b5c6d7e8f9012345a6b7c8d",
        file: "Mistral-Small-3-24B-Q4_K_M.gguf", bytes: 14_300_000_000,
        sha256: "3c4d5e6f708192a3b4c5d6e7f8091a2b3c4d5e6f708192a3b4c5d6e7f8091a2b3c",
        usesTools: true
      ),
      verdict: .no, purpose: "Needs more room than an iPhone has."
    ),
  ]

  static let previewStates: [String: PhoneModelState] = [
    previewCatalog[0].id: .loading(done: 1_200_000_000, of: 2_700_000_000),
    previewCatalog[1].id: .ready,
    previewCatalog[2].id: .paused(done: 2_400_000_000, of: 4_900_000_000),
  ]
}

nonisolated extension DependencyValues {
  var phoneModels: PhoneModelsClient {
    get { self[PhoneModelsClient.self] }
    set { self[PhoneModelsClient.self] = newValue }
  }
}
