import Foundation

nonisolated extension OpenCodeClient {
  /// Signs this phone up with the computer's own push sender and answers the
  /// computer's public key (`PUT /api/experimental/push/device/<id>`).
  @concurrent
  static func requestRegisterPushDevice(
    _ server: OpenCodeServer,
    ref: String,
    callbackURL: URL,
    expiresAt: Date,
    publicKey: String,
    name: String,
    level: String,
    off: [String]
  ) async throws(OpenCodeClientError) -> String {
    struct Settings: Encodable {
      var `default`: String
      var off: [String]?
    }
    struct Body: Encodable {
      var callbackURL: URL
      var expiresAt: Int64
      var publicKey: String
      var platform: String
      var name: String
      var settings: Settings
    }
    struct Reply: Decodable, Sendable {
      struct Registered: Decodable, Sendable { var publicKey: String }
      var data: Registered
    }
    let reply: Reply = try await request(
      path: "/api/experimental/push/device/\(ref)", method: "PUT",
      body: encodedBody(
        Body(
          callbackURL: callbackURL,
          expiresAt: Int64((expiresAt.timeIntervalSince1970 * 1_000).rounded()),
          publicKey: publicKey,
          platform: "ios",
          name: name,
          settings: Settings(default: level, off: off.isEmpty ? nil : off)
        ),
        describing: "device"
      ),
      timeout: 3, retry: .once, followsRedirects: false, server: server
    )
    return reply.data.publicKey
  }

  /// Stops the computer sending this phone notifications (`DELETE` the same route).
  @concurrent
  static func requestRemovePushDevice(_ server: OpenCodeServer, ref: String) async throws(OpenCodeClientError) {
    _ = try await perform(
      path: "/api/experimental/push/device/\(ref)", method: "DELETE",
      timeout: 3, retry: .once, followsRedirects: false, server: server
    )
  }

  /// Whether the computer sends notifications itself; an older one has no route
  /// for them and answers 404.
  @concurrent
  static func requestOffersPush(_ server: OpenCodeServer) async throws(OpenCodeClientError) -> Bool {
    do throws(OpenCodeClientError) {
      _ = try await perform(
        path: "/api/experimental/push", timeout: 3, retry: .once, followsRedirects: false, server: server
      )
      return true
    } catch {
      if error.statusCode == 404 { return false }
      throw error
    }
  }

  /// The sessions the computer sends no notifications for to this phone; nil
  /// when it doesn't know the phone.
  @concurrent
  static func requestMutedPushSessions(
    _ server: OpenCodeServer, ref: String
  ) async throws(OpenCodeClientError) -> Set<String>? {
    struct Reply: Decodable, Sendable {
      struct Device: Decodable, Sendable {
        struct Bell: Decodable, Sendable { var level: String }
        var id: String
        var sessions: [String: Bell]
      }
      struct Info: Decodable, Sendable { var devices: [Device] }
      var data: Info
    }
    let reply: Reply = try await request(
      path: "/api/experimental/push", timeout: 3, retry: .once, followsRedirects: false, server: server
    )
    guard let device = reply.data.devices.first(where: { $0.id == ref }) else { return nil }
    return Set(device.sessions.filter { $0.value.level == "none" }.keys)
  }

  /// Silences one session for this phone (`PUT` with level `none`) or lets it
  /// follow the phone's choice again (`DELETE`).
  @concurrent
  static func requestSetPushSessionMuted(
    _ server: OpenCodeServer, ref: String, sessionID: String, muted: Bool
  ) async throws(OpenCodeClientError) {
    struct Bell: Encodable { var level: String }
    var body: Data?
    if muted { body = try encodedBody(Bell(level: "none"), describing: "bell") }
    _ = try await perform(
      path: "/api/experimental/push/device/\(ref)/session/\(sessionID)",
      method: muted ? "PUT" : "DELETE",
      body: body,
      timeout: 3, retry: .once, followsRedirects: false, server: server
    )
  }
}
