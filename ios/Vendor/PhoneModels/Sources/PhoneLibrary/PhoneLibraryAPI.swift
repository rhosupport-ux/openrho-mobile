// The surface other code already counts on. Keep these names and types; add what you need beside them.
import CryptoKit
import Foundation

/// One file of a model that is more than one file: where it lies inside the model's folder, how many bytes it
/// has, and what it must hash to. `repo` and `commit` are set only for a file that lies in another repo than the
/// card's, as a voice sample does.
public struct PhoneModelFile: Codable, Hashable, Sendable {
  public var path: String
  public var bytes: Int64
  public var sha256: String
  public var repo: String?
  public var commit: String?
  /// The file's name in its repo, only when the engine wants it under another one, as `path` says.
  public var from: String?

  public init(
    path: String, bytes: Int64, sha256: String, repo: String? = nil, commit: String? = nil, from: String? = nil
  ) {
    self.path = path
    self.bytes = bytes
    self.sha256 = sha256
    self.repo = repo
    self.commit = commit
    self.from = from
  }
}

/// One model: where it comes from and what it must hash to. A model of one file has `files` nil, as every card
/// written before this was added does. A model of several files lists them in `files`, and then `bytes` is their
/// sum and `sha256` is the hash of the list itself, made by `sha256(of:)`.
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
  /// The files of a model that is more than one file. Nil for a model of one file.
  public var files: [PhoneModelFile]?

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
    usesTools: Bool,
    files: [PhoneModelFile]? = nil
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
    self.files = files
  }

  /// The hash of a list of files: one line for each, sorted by path, joined with a line break, as UTF-8. A line is
  /// `path sha256 bytes`, then `repo` and `commit` when the file gives them. The sha256 in a line is lower case,
  /// so the same list always gives the same value. This is the ONE place the list is turned into a hash.
  public static func sha256(of files: [PhoneModelFile]) -> String {
    let text = files.sorted { $0.path < $1.path }.map { file -> String in
      var line = "\(file.path) \(file.sha256.lowercased()) \(file.bytes)"
      if let repo = file.repo {
        line += " \(repo)"
      }
      if let commit = file.commit {
        line += " \(commit)"
      }
      if let from = file.from {
        line += " \(from)"
      }
      return line
    }.joined(separator: "\n")
    return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
  }
}

extension PhoneModelCard {
  /// Why this card cannot be fetched as it stands, or nil when it can. A card of several files must add up: every
  /// path must be a name the library can use, the sizes must make `bytes`, and the list must hash to `sha256`.
  /// The fetch asks this before it asks the network for anything.
  public func refusal() -> PhoneModelFailure? {
    guard let files else { return nil }
    let mismatch = PhoneModelFailure.other("The model's card does not match its files.")
    if files.isEmpty { return mismatch }
    let badPath = PhoneModelFailure.other("A file of the model has a name the library cannot use.")
    var sum: Int64 = 0
    var seen = Set<String>()
    for file in files {
      if Self.pathProblem(file.path) != nil { return badPath }
      if file.bytes < 0 { return mismatch }
      let (next, overflow) = sum.addingReportingOverflow(file.bytes)
      if overflow { return mismatch }
      sum = next
      if !seen.insert(file.path.lowercased()).inserted { return badPath }
    }
    if sum != bytes { return mismatch }
    if Self.sha256(of: files) != sha256.lowercased() { return mismatch }
    return nil
  }

  /// Why a file's path cannot be used, or nil. A path is a stranger's text: it must stay inside the model's folder
  /// and must not take a name the library uses itself.
  private static func pathProblem(_ path: String) -> PhoneModelFailure? {
    let problem = PhoneModelFailure.other("A file of the model has a name the library cannot use.")
    if path.isEmpty || path.hasPrefix("/") || path.contains("\\") { return problem }
    let parts = path.split(separator: "/", omittingEmptySubsequences: false)
    for part in parts where part.isEmpty || part == ".." || part.hasPrefix(".") {
      return problem
    }
    let lower = path.lowercased()
    if lower == "about.json" || lower == "loading.json" { return problem }
    return nil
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
