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

  /// The memberwise init of a public struct is hidden. Apps and tests need this.
  public init(
    name: String,
    maker: String,
    country: String,
    licence: String,
    repo: String,
    commit: String,
    file: String,
    bytes: Int64,
    sha256: String,
    usesTools: Bool
  ) {
    self.name = name
    self.maker = maker
    self.country = country
    self.licence = licence
    self.repo = repo
    self.commit = commit
    self.file = file
    self.bytes = bytes
    self.sha256 = sha256
    self.usesTools = usesTools
  }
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

  public init(repo: String, downloads: Int, isGated: Bool) {
    self.repo = repo
    self.downloads = downloads
    self.isGated = isGated
  }
}
