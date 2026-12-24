// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import Foundation

nonisolated extension OpenCodeClient {
  /// Whether this address answers as this server. Probes race every address
  /// and the first verified one wins; retrying a dead address would hold
  /// that choice up, so a probe is sent once. A redirect (a captive portal),
  /// a page that isn't the V2 info, or a 401 (another server, or a password
  /// that no longer works) doesn't count. With a password, the answer itself
  /// proves the server holds it; without one, an address on someone else's
  /// network could be any OpenCode server, so its own address list must
  /// include one of ours.
  @concurrent
  static func requestHealth(_ server: OpenCodeServer) async throws(OpenCodeClientError) {
    let info: ServerInfoPayload = try await request(
      path: "/api/info", timeout: ServerLinkStore.probeTimeout, retry: .once,
      followsRedirects: false, isConnectionProbe: true, server: server
    )
    guard info.identifies(server) else {
      throw OpenCodeClientError(message: "A different OpenRho server answered at this address.")
    }
    await OpenCodeReadCache.shared.storeServerVersion(info.version, for: server.persistenceID)
  }

  /// `/api/info`'s health from the first address that answers as this
  /// server. Every address is raced once, as a probe is, and nothing is
  /// remembered: a page that watches computers never moves the one in use.
  @concurrent
  static func requestAtWorkInfo(_ server: OpenCodeServer) async throws(OpenCodeClientError) -> OpenCodeAtWorkInfo {
    let candidates = server.candidateURLs
    let outcome = await withTaskGroup(
      of: Result<OpenCodeAtWorkInfo, OpenCodeClientError>.self,
      returning: Result<OpenCodeAtWorkInfo, OpenCodeClientError>.self
    ) { group in
      for url in candidates {
        let candidate = server.at(url: url)
        group.addTask {
          await NetworkRetry.$policy.withValue(.once) {
            do throws(OpenCodeClientError) {
              let info: ServerInfoPayload = try await request(
                path: "/api/info", timeout: ServerLinkStore.probeTimeout, retry: .once,
                followsRedirects: false, isConnectionProbe: true, server: candidate
              )
              guard info.identifies(candidate) else {
                throw OpenCodeClientError(message: "A different OpenRho server answered at this address.")
              }
              return .success(OpenCodeAtWorkInfo(server: candidate, health: info.health?.health))
            } catch {
              return .failure(error)
            }
          }
        }
      }
      var failures: [OpenCodeClientError] = []
      while let result = await group.next() {
        switch result {
        case .success:
          group.cancelAll()
          return result
        case let .failure(error):
          failures.append(error)
        }
      }
      let details = failures.flatMap(\.connectionFailures)
      var failure = failures.first(where: { $0.statusCode == 401 }) ?? failures.last
        ?? OpenCodeClientError(message: OpenCodeClientError.unreachableMessage)
      failure.connectionFailures = details
      return .failure(failure)
    }
    return try outcome.get()
  }

  private struct DefaultLocationPayload: Decodable, Sendable { var directory: String }

  /// The server's default location (`GET /api/location` with no directory).
  @concurrent
  static func requestDefaultDirectory(_ server: OpenCodeServer) async -> String? {
    let payload: DefaultLocationPayload? = try? await request(path: "/api/location", retry: .once, server: server)
    return payload.flatMap { $0.directory.isEmpty ? nil : $0.directory }
  }

  @concurrent
  static func requestRedeemPairing(_ link: OpenCodePairingLink) async throws(OpenCodeClientError) -> OpenCodeServer {
    // Which address the phone can reach depends on its network, so every
    // listed one is tried at once. The code is single-use: at most one
    // redemption succeeds, and the others fail with 401 or a network error.
    let candidates = link.redeemOrigins
    let outcome = await withTaskGroup(
      of: Result<OpenCodeServer, OpenCodeClientError>.self,
      returning: Result<OpenCodeServer, OpenCodeClientError>.self
    ) { group in
      for origin in candidates {
        group.addTask {
          // The connect route is unauthenticated; the single-use code is the credential.
          let anonymous = OpenCodeServer(url: origin, username: "opencode", password: "", headers: [.init(name: PairedDeviceName.nameHeader, value: PairedDeviceName.encoded)])
          do throws(OpenCodeClientError) {
            // The server spends the code as the request arrives, so giving up early
            // leaves only a used code. A first request through a remote tunnel
            // (`opencode pair --remote`) takes several seconds on a slow network.
            // A GET, but it spends the code: never sent twice, and never follows redirects.
            let session: PairingSessionPayload = try await request(
              path: "/auth/connect/\(link.code)", timeout: 15, idempotency: .unsafe, retry: .once,
              followsRedirects: false, isConnectionProbe: true, server: anonymous
            )
            var server = OpenCodeServer(url: origin, username: "opencode", password: session.token)
            // Whoever minted the link picked its name for this server, so it wins over the computer's own.
            server.name = link.name ?? session.deviceName
            return .success(server)
          } catch {
            return .failure(error)
          }
        }
      }
      var failures: [OpenCodeClientError] = []
      while let result = await group.next() {
        switch result {
        case let .success(server):
          group.cancelAll()
          return .success(server)
        case let .failure(error):
          failures.append(error)
        }
      }
      return .failure(pairingFailure(failures))
    }
    var server: OpenCodeServer
    switch outcome {
    case let .success(redeemed): server = redeemed
    case let .failure(error): throw error
    }
    // Other reachable addresses (LAN, tailnet) let the phone reconnect when it
    // changes networks. The server's own list is optional: an older server
    // without it still pairs.
    var reported: [String] = []
    if let info: ServerInfoPayload = try? await request(path: "/api/info", server: server) {
      if let urls = info.urls { reported = urls }
      server.reportedHostname = info.hostname.flatMap(OpenCodeServer.displayName(fromHostname:))
    }
    var seen: Set<String> = [server.url]
    server.alternateURLs = (candidates + reported)
      .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
      .filter { !OpenCodeServer.isLoopback($0) && OpenCodeServer(url: $0, username: "", password: "").endpoint(path: "/") != nil }
      .filter { seen.insert($0).inserted }
    return server
  }

  /// The most telling reason no address redeemed the code: a server that
  /// answered beats one that couldn't be reached.
  static func pairingFailure(_ failures: [OpenCodeClientError]) -> OpenCodeClientError {
    let details = failures.flatMap(\.connectionFailures)
    if failures.contains(where: { $0.statusCode == 401 }) {
      return OpenCodeClientError(
        message: "Couldn’t pair because this code expired or was already used. Pairing links work once and expire quickly—link previews in Messages or Slack can use them up. Open Machines › Pair a Phone in OpenRho on your computer (older versions: Settings › Pairing) to make a fresh code.",
        statusCode: 401, connectionFailures: details
      )
    }
    if failures.contains(where: { $0.statusCode == 404 }) {
      return OpenCodeClientError(
        message: "Couldn’t pair because this computer doesn’t know pairing links yet. Update OpenRho on it, or enter the server manually.",
        statusCode: 404, connectionFailures: details
      )
    }
    var failure = failures.last ?? OpenCodeClientError(message: "Couldn’t reach the OpenRho server")
    failure.connectionFailures = details
    return failure
  }

  /// Exchange public keys on the saved server, never on the push relay. A plain LAN
  /// connection can't authenticate this exchange; use a paired HTTPS alternate if available.
  @concurrent
  static func pairNotificationPreview(
    server: OpenCodeServer, callbackURL: URL, ref: String, publicKey: String
  ) async throws(OpenCodeClientError) -> String {
    struct Input: Encodable { var callbackURL: URL; var ref: String; var publicKey: String }
    struct Body: Encodable { var input: Input }
    struct Reply: Decodable, Sendable {
      struct Output: Decodable, Sendable { var publicKey: String }
      var output: Output
    }
    guard let secure = server.candidateURLs.first(where: { URLComponents(string: $0)?.scheme?.lowercased() == "https" }) else {
      throw OpenCodeClientError(message: "Encrypted notification previews need an HTTPS server connection.")
    }
    let response: Reply = try await request(
      path: "/api/rpc/mobile-notifications/pair", method: "POST",
      body: encodedBody(Body(input: .init(callbackURL: callbackURL, ref: ref, publicKey: publicKey))),
      timeout: 3, idempotency: .idempotent, retry: .once, followsRedirects: false, server: server.at(url: secure)
    )
    return response.output.publicKey
  }

  @concurrent
  static func requestNotifyPluginStatus(_ server: OpenCodeServer) async throws(OpenCodeClientError) -> OpenCodeNotifyPluginStatus {
    /// Lenient: the list mixes builtins and packages, and only the ID and
    /// status matter here.
    struct Plugin: Decodable, Sendable {
      struct State: Decodable, Sendable { var status: String? }
      var id: String?
      var state: State?
    }
    let payload: DataPayload<[Plugin]> = try await request(path: "/api/plugin", server: server)
    guard let plugin = payload.data.first(where: { $0.id == OpenCodeNotifyPluginStatus.pluginID }) else { return .missing }
    return plugin.state?.status == "active" ? .active : .inactive
  }
}
