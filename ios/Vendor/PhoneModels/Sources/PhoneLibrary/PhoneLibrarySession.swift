import Foundation

/// What one web call returned. Header names are lower case.
public struct PhoneHTTPResult: Sendable, Equatable {
  public var status: Int
  public var headers: [String: String]
  public var body: Data
  public var url: URL

  public init(status: Int, headers: [String: String], body: Data, url: URL) {
    var lowered: [String: String] = [:]
    for (name, value) in headers {
      lowered[name.lowercased()] = value
    }
    self.status = status
    self.headers = lowered
    self.body = body
    self.url = url
  }

  public func header(_ name: String) -> String? {
    headers[name.lowercased()]
  }
}

/// The app hands in a real session. Tests hand in a fake. No file locks: a sleeping app that holds one in a shared folder is ended.
public protocol PhoneLibrarySession: Sendable {
  func perform(_ request: URLRequest, writeBodyTo: URL?, allowsCellular: Bool) async throws -> PhoneHTTPResult
  /// Stops the downloads writing into this folder now. A piece that was not finished is fetched again later.
  func cancelDownloads(in folder: URL) async
  func freeBytes(in folder: URL) async throws -> Int64
  func isOffline() async -> Bool
  func isCellular() async -> Bool
}

/// The sign-in secret stays on huggingface.co. It is never copied onto the file host the website points at.
public enum PhoneDownloadGuard {
  public static func authorization(for url: URL, secret: String?) -> String? {
    guard let secret, !secret.isEmpty else { return nil }
    guard url.host?.lowercased() == "huggingface.co" else { return nil }
    if secret.hasPrefix("Bearer ") { return secret }
    return "Bearer \(secret)"
  }

  public static func strippingSecret(_ request: URLRequest) -> URLRequest {
    var copy = request
    if copy.url?.host?.lowercased() != "huggingface.co" {
      copy.setValue(nil, forHTTPHeaderField: "Authorization")
    }
    return copy
  }

  public static func request(url: URL, range: String?, secret: String?) -> URLRequest {
    var request = URLRequest(url: url)
    request.httpMethod = "GET"
    if let range {
      request.setValue(range, forHTTPHeaderField: "Range")
    }
    if let header = authorization(for: url, secret: secret) {
      request.setValue(header, forHTTPHeaderField: "Authorization")
    }
    return strippingSecret(request)
  }
}

enum PhoneLibraryHTTP {
  static func isRedirect(_ status: Int) -> Bool {
    [301, 302, 303, 307, 308].contains(status)
  }

  static func failure(for result: PhoneHTTPResult, repo: String) -> PhoneModelFailure? {
    if result.status == 401 {
      if result.header("x-error-code") == "GatedRepo" {
        return .gated(repo: repo)
      }
      return .other("The website refused the download.")
    }
    if result.status == 404 { return .gone }
    if isRedirect(result.status) || result.status == 200 || result.status == 206 { return nil }
    return .other("The download stopped (\(result.status)).")
  }

  static func mapped(_ error: Error) -> PhoneModelFailure {
    if let failure = error as? PhoneModelFailure { return failure }
    if error is CancellationError { return .other("The download was stopped.") }
    if let cocoa = error as? CocoaError, cocoa.code == .fileWriteOutOfSpace {
      return .noSpace(needed: 0, free: 0)
    }
    if let urlError = error as? URLError {
      switch urlError.code {
      case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .timedOut, .internationalRoamingOff:
        return .offline
      case .dataNotAllowed:
        return .needsWiFi
      default:
        return .other("The download stopped.")
      }
    }
    return .other("The download stopped.")
  }
}
