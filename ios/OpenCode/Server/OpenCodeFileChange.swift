import Foundation

/// One file the last job changed (`GET /api/session/:sessionID/diff`).
nonisolated struct OpenCodeFileChange: Decodable, Equatable, Identifiable, Sendable {
  var file: String
  var patch: String
  var additions: Int
  var deletions: Int
  var status: String

  var id: String { file }
  var name: String { (file as NSString).lastPathComponent }
  var folder: String { (file as NSString).deletingLastPathComponent }
}

nonisolated extension OpenCodeClient {
  /// The files changed since the newest message of yours, in one chat.
  static func requestFileChanges(_ server: OpenCodeServer, sessionID: String) async throws(OpenCodeClientError) -> [OpenCodeFileChange] {
    let payload: DataPayload<[OpenCodeFileChange]> = try await request(
      path: "/api/session/\(sessionID)/diff", query: [URLQueryItem(name: "context", value: "3")], server: server
    )
    return payload.data
  }
}
