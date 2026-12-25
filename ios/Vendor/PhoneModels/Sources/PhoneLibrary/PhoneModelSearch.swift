import Foundation

/// One model file found on the website, at one fixed commit.
public struct PhoneGGUFFile: Equatable, Sendable, Identifiable {
  public var id: String { sha256 }
  public var file: String
  public var bytes: Int64
  public var sha256: String

  public init(file: String, bytes: Int64, sha256: String) {
    self.file = file
    self.bytes = bytes
    self.sha256 = sha256
  }
}

/// Search, then the files of one repo at one commit, so a found model can become a card.
public struct PhoneModelSearch: Sendable {
  /// Files bigger than this are left out. 8 GB.
  public static let maxFileBytes: Int64 = 8 * 1024 * 1024 * 1024

  private let session: any PhoneLibrarySession

  public init(session: any PhoneLibrarySession) {
    self.session = session
  }

  public func search(_ words: String) async throws -> [PhoneModelHit] {
    var address = URLComponents(string: "https://huggingface.co/api/models")
    address?.queryItems = [
      URLQueryItem(name: "search", value: words), URLQueryItem(name: "filter", value: "gguf"),
      URLQueryItem(name: "sort", value: "downloads"), URLQueryItem(name: "direction", value: "-1"),
      URLQueryItem(name: "limit", value: "20"),
      URLQueryItem(name: "expand[]", value: "gated"), URLQueryItem(name: "expand[]", value: "downloads"),
    ]
    guard let url = address?.url else {
      throw PhoneModelFailure.other("The list could not be read.")
    }
    let result = try await get(url)
    let rows = try JSONDecoder().decode([SearchRow].self, from: result.body)
    return rows.compactMap { row in
      guard !PhoneModelBan.hides(repo: row.id) else { return nil }
      return PhoneModelHit(repo: row.id, downloads: row.downloads ?? 0, isGated: row.gated?.isGated ?? false)
    }
  }

  /// The commit the website is showing right now. Pass it to `files` so the card does not follow a moving name.
  public func headCommit(repo: String) async throws -> String {
    if PhoneModelBan.hides(repo: repo) {
      throw PhoneModelFailure.other("That maker is not offered.")
    }
    guard let url = URL(string: "https://huggingface.co/api/models/\(PhoneModelBan.escaped(repo))") else {
      throw PhoneModelFailure.other("The list could not be read.")
    }
    let result = try await get(url)
    let info = try JSONDecoder().decode(ModelInfo.self, from: result.body)
    guard let sha = info.sha, !sha.isEmpty, sha != "main" else {
      throw PhoneModelFailure.other("The website did not name a fixed version.")
    }
    return sha
  }

  /// GGUF files at one commit, with size and the check value. Split files, files over 8 GB, and picture helpers are left out.
  public func files(repo: String, commit: String) async throws -> [PhoneGGUFFile] {
    if PhoneModelBan.hides(repo: repo) { return [] }
    guard let url = URL(string: "https://huggingface.co/api/models/\(PhoneModelBan.escaped(repo))/tree/\(PhoneModelBan.escaped(commit))") else {
      throw PhoneModelFailure.other("The list could not be read.")
    }
    let result = try await get(url)
    let items = try JSONDecoder().decode([TreeItem].self, from: result.body)
    return items.compactMap(PhoneModelBan.keep)
  }

  /// A found file becomes a card. It has not been asked the tool questions, so connectors stay off.
  public func card(
    repo: String,
    commit: String,
    file: PhoneGGUFFile,
    name: String,
    maker: String,
    country: String,
    licence: String
  ) -> PhoneModelCard {
    PhoneModelCard(
      name: name,
      maker: maker,
      country: country,
      licence: licence,
      repo: repo,
      commit: commit,
      file: file.file,
      bytes: file.bytes,
      sha256: file.sha256.lowercased(),
      usesTools: false
    )
  }

  private func get(_ url: URL) async throws -> PhoneHTTPResult {
    if await session.isOffline() { throw PhoneModelFailure.offline }
    let result: PhoneHTTPResult
    do {
      result = try await session.perform(URLRequest(url: url), writeBodyTo: nil, allowsCellular: true)
    } catch {
      throw PhoneLibraryHTTP.mapped(error)
    }
    if result.status == 401, result.header("x-error-code") == "GatedRepo" {
      throw PhoneModelFailure.gated(repo: repoName(from: url))
    }
    if result.status == 404 { throw PhoneModelFailure.gone }
    guard result.status == 200 else {
      throw PhoneModelFailure.other("The list could not be read.")
    }
    return result
  }

  private func repoName(from url: URL) -> String {
    let parts = url.path.split(separator: "/").map(String.init)
    if let models = parts.firstIndex(of: "models"), parts.count > models + 2 {
      return parts[models + 1] + "/" + parts[models + 2]
    }
    return url.path
  }
}

enum PhoneModelBan {
  static func hides(repo: String) -> Bool {
    let lower = repo.lowercased()
    let org = lower.split(separator: "/").first.map(String.init) ?? lower
    if org.hasPrefix("sber") || org == "ai-forever" || org == "gigachat" || org == "kandinsky" {
      return true
    }
    if lower.contains("ai-forever") || lower.contains("gigachat") || lower.contains("kandinsky") {
      return true
    }
    return false
  }

  static func escaped(_ text: String) -> String {
    text.split(separator: "/").map { part in
      String(part).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(part)
    }.joined(separator: "/")
  }

  fileprivate static func keep(_ item: TreeItem) -> PhoneGGUFFile? {
    guard item.type == nil || item.type == "file" else { return nil }
    let name = item.path
    guard name.lowercased().hasSuffix(".gguf") else { return nil }
    if name.lowercased().contains("mmproj") { return nil }
    if name.lowercased().contains(".part") { return nil }
    if name.range(of: #"\d+-of-\d+"#, options: .regularExpression) != nil { return nil }
    let bytes = item.lfs?.size ?? item.size ?? 0
    if bytes > PhoneModelSearch.maxFileBytes { return nil }
    guard let oid = item.lfs?.oid?.lowercased(), !oid.isEmpty else { return nil }
    return PhoneGGUFFile(file: name, bytes: bytes, sha256: oid)
  }
}

private struct SearchRow: Decodable {
  var id: String
  var downloads: Int?
  var gated: GatedFlag?
}

private struct ModelInfo: Decodable {
  var sha: String?
}

private struct TreeItem: Decodable {
  var type: String?
  var path: String
  var size: Int64?
  var lfs: LFS?

  struct LFS: Decodable {
    var oid: String?
    var size: Int64?
  }
}

private enum GatedFlag: Decodable {
  case bool(Bool)
  case text(String)

  init(from decoder: Decoder) throws {
    let box = try decoder.singleValueContainer()
    if let value = try? box.decode(Bool.self) {
      self = .bool(value)
      return
    }
    if let value = try? box.decode(String.self) {
      self = .text(value)
      return
    }
    self = .bool(false)
  }

  var isGated: Bool {
    switch self {
    case .bool(let value): return value
    case .text(let value): return value != "false" && !value.isEmpty
    }
  }
}
