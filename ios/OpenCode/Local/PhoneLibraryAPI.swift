// The surface other code already counts on. Keep these names and types; add what you need beside them.
import Foundation

/// One model file, exactly: where it comes from and what it must hash to.
public struct PhoneModelCard: Codable, Hashable, Sendable, Identifiable {
  public var id: String { sha256 }
  public var name: String          // "Qwen3.5 4B"
  public var maker: String         // "Alibaba"
  public var country: String       // "China"
  public var licence: String       // "Apache-2.0"
  public var repo: String          // "unsloth/Qwen3.5-4B-GGUF"
  public var commit: String        // full commit, never "main"
  public var file: String
  public var bytes: Int64
  public var sha256: String        // lower case hex
  /// Asked 20 real tool questions and passed. Only such a model is ever offered connectors.
  public var usesTools: Bool
}

public enum PhoneModelVerdict: String, Codable, Sendable { case well, slowly, no }

public enum PhoneModelState: Equatable, Sendable {
  case none
  case loading(done: Int64, of: Int64)
  case paused(done: Int64, of: Int64)
  case checking
  case ready
  case failed(PhoneModelFailure)
}

public enum PhoneModelFailure: Error, Equatable, Sendable {
  case noSpace(needed: Int64, free: Int64)
  case needsWiFi
  case offline
  case gated(repo: String)        // Hugging Face wants an account that accepted the terms
  case gone                       // 404 or the commit no longer has the file
  case wrongFile                  // the hash does not match: the pieces are thrown away
  case other(String)
}

public struct PhoneModelHit: Equatable, Sendable, Identifiable {
  public var id: String { repo }
  public var repo: String
  public var downloads: Int
  public var isGated: Bool
}

// MARK: - Added beside the surface above

/// One card as the page shows it: the card itself, how it runs on this iPhone,
/// and the one plain line that says what it is good for.
///
/// `PhoneModelCard` is the other worker's wire type and stays as it is; the
/// verdict and the line live here so a card is never changed to carry them.
public struct PhoneModelOffer: Equatable, Sendable, Identifiable {
  public var id: String { card.id }
  public var card: PhoneModelCard
  public var verdict: PhoneModelVerdict
  /// "Writes and checks code on the phone." One plain line, no jargon.
  public var purpose: String

  public init(card: PhoneModelCard, verdict: PhoneModelVerdict, purpose: String) {
    self.card = card
    self.verdict = verdict
    self.purpose = purpose
  }
}

/// One file of a model on Hugging Face, with the size the person pays in space.
public struct PhoneModelFile: Equatable, Sendable, Identifiable {
  public var id: String { name }
  public var name: String
  public var bytes: Int64
  /// "Q4_K_M", "BF16": how the file was packed. Nil when the maker does not say.
  public var shape: String?

  public init(name: String, bytes: Int64, shape: String? = nil) {
    self.name = name
    self.bytes = bytes
    self.shape = shape
  }
}

/// What a search hit opens into: the files it comes as, and who made it.
public struct PhoneModelDetails: Equatable, Sendable {
  public var repo: String
  public var isGated: Bool
  public var files: [PhoneModelFile]
  /// The licence the maker gives, when the page names one.
  public var licence: String?
  /// What the model is good for, in one plain line, when the page says it.
  public var purpose: String?

  public init(
    repo: String, isGated: Bool, files: [PhoneModelFile], licence: String? = nil, purpose: String? = nil
  ) {
    self.repo = repo
    self.isGated = isGated
    self.files = files
    self.licence = licence
    self.purpose = purpose
  }
}

/// The iPhone's own space, in bytes.
public struct PhoneMemory: Equatable, Sendable {
  public var freeBytes: Int64
  public var totalBytes: Int64

  public init(freeBytes: Int64, totalBytes: Int64) {
    self.freeBytes = freeBytes
    self.totalBytes = totalBytes
  }

  /// Space already taken by everything on the iPhone, models included.
  public var usedBytes: Int64 { max(0, totalBytes - freeBytes) }
}

/// Apple's own model, which the iPhone answers with and nobody downloads.
public struct AppleOnDeviceModel: Equatable, Sendable {
  /// "Apple Intelligence".
  public var name: String
  /// True once the iPhone has it turned on and its files are there.
  public var isReady: Bool

  public init(name: String, isReady: Bool) {
    self.name = name
    self.isReady = isReady
  }
}

/// How the iPhone reaches the internet right now.
public enum PhoneLink: String, Equatable, Sendable {
  case wifi, mobile, offline
}

/// One search result, with what this iPhone makes of it.
public struct PhoneModelSearchHit: Equatable, Sendable, Identifiable {
  public var id: String { hit.repo }
  public var hit: PhoneModelHit
  /// How it would run here. Nil while the page has not worked it out.
  public var verdict: PhoneModelVerdict?
  /// The model's name as the maker writes it, when the search knows it.
  public var title: String?

  public init(hit: PhoneModelHit, verdict: PhoneModelVerdict? = nil, title: String? = nil) {
    self.hit = hit
    self.verdict = verdict
    self.title = title
  }
}

/// Why a search came back with nothing it could show.
public enum PhoneSearchFailure: Error, Equatable, Sendable {
  case offline
  /// Hugging Face refused the key saved on this iPhone.
  case wrongKey
  case other(String)
}

/// What Hugging Face says about the key saved on this iPhone.
public enum PhoneKeyCheck: Equatable, Sendable {
  case works
  /// Hugging Face refused the key.
  case wrongKey
  /// No key is saved.
  case noKey
  case offline
  case other(String)
}

/// The page's Hugging Face address: one place, so the row and the details sheet agree.
public enum PhoneModelLink {
  public static func page(for repo: String) -> URL? {
    URL(string: "https://huggingface.co/\(repo)")
  }
}
