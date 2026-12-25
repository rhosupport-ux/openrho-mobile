import Foundation
import NIOConcurrencyHelpers
import NIOCore
import NIOPosix
import NIOSSH

#if canImport(CryptoKit)
  import CryptoKit
#else
  import Crypto
#endif

nonisolated struct SshAddress: Equatable, Sendable {
  var host: String
  var port = 22
  var user: String
}

nonisolated enum SshRefusal: Error, Equatable {
  /// Never seen before: the person compares the fingerprint and says yes, then it opens with it.
  case newServer(String)
  /// Another key than the one the person said yes to. Nothing was sent, and there is no way past it here.
  case changedServer(String)
  /// The server doesn't know this phone's key.
  case keyNotThere
  case unreachable
}

/// A connection to one server, signed in with the phone's key, for any number of terminals.
nonisolated final class SshLine: Sendable {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor

  private let channel: any Channel

  private init(channel: any Channel) { self.channel = channel }

  var isUp: Bool { channel.isActive }

  /// Throws an `SshRefusal`.
  static func open(_ address: SshAddress, key: NIOSSHPrivateKey, trusted: Set<String>) async throws -> SshLine {
    let loop = MultiThreadedEventLoopGroup.singleton.next()
    let signedIn = loop.makePromise(of: Void.self)
    let door = SshDoor(signedIn: signedIn)
    let connecting = ClientBootstrap(group: loop)
      .connectTimeout(.seconds(10))
      .channelOption(.tcpOption(.tcp_nodelay), value: 1)
      // A line that broke without a word is noticed within half a minute.
      .channelOption(.socketOption(.so_keepalive), value: 1)
      .channelOption(.tcpOption(.init(rawValue: aliveAfter)), value: 15)
      .channelOption(.tcpOption(.init(rawValue: CInt(TCP_KEEPINTVL))), value: 5)
      .channelOption(.tcpOption(.init(rawValue: CInt(TCP_KEEPCNT))), value: 3)
      .channelInitializer { channel in
        channel.eventLoop.makeCompletedFuture {
          let client = SSHClientConfiguration(
            userAuthDelegate: SshSignIn(user: address.user, key: key, signedIn: signedIn),
            serverAuthDelegate: SshHostCheck(trusted: trusted, signedIn: signedIn)
          )
          let handler = NIOSSHHandler(role: .client(client), allocator: channel.allocator, inboundChildChannelInitializer: nil)
          try channel.pipeline.syncOperations.addHandlers([handler, door])
        }
      }
      .connect(host: address.host, port: address.port)
    let channel: any Channel
    do { channel = try await connecting.get() } catch {
      signedIn.fail(SshRefusal.unreachable)
      throw SshRefusal.unreachable
    }
    let late = loop.scheduleTask(in: .seconds(20)) { signedIn.fail(SshRefusal.unreachable) }
    defer { late.cancel() }
    do { try await signedIn.futureResult.get() } catch {
      channel.close(promise: nil)
      throw error as? SshRefusal ?? .unreachable
    }
    return SshLine(channel: channel)
  }

  /// What `command` says.
  func run(_ command: String) async throws -> String {
    let session = try await session()
    try await session.ask(SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true))
    let said = NIOLockedValueBox(Data())
    try await session.hear { part in said.withLockedValue { $0.append(part) } }
    return String(decoding: said.withLockedValue { $0 }, as: UTF8.self)
  }

  /// One terminal. `command` nil is the person's own shell.
  func shell(_ command: String?, cols: Int, rows: Int) async throws -> SshShell {
    let session = try await session()
    try await session.ask(
      SSHChannelRequestEvent.PseudoTerminalRequest(
        wantReply: false, term: "xterm-256color", terminalCharacterWidth: cols, terminalRowHeight: rows,
        terminalPixelWidth: 0, terminalPixelHeight: 0, terminalModes: SSHTerminalModes([:])
      )
    )
    if let command {
      try await session.ask(SSHChannelRequestEvent.ExecRequest(command: command, wantReply: true))
    } else {
      try await session.ask(SSHChannelRequestEvent.ShellRequest(wantReply: true))
    }
    return session
  }

  func close() { channel.close(promise: nil) }

  private func session() async throws -> SshShell {
    let exit = NIOLockedValueBox<Int?>(nil)
    let wrapped = NIOLockedValueBox<NIOAsyncChannel<SSHChannelData, SSHChannelData>?>(nil)
    let channel = channel
    let opened = channel.eventLoop.makePromise(of: (any Channel).self)
    channel.eventLoop.execute {
      do {
        try channel.pipeline.syncOperations.handler(type: NIOSSHHandler.self).createChannel(opened) { child, _ in
          child.eventLoop.makeCompletedFuture {
            try child.pipeline.syncOperations.addHandler(SshEnding(exit: exit))
            let session = try NIOAsyncChannel<SSHChannelData, SSHChannelData>(wrappingChannelSynchronously: child)
            wrapped.withLockedValue { $0 = session }
          }
        }
      } catch {
        opened.fail(error)
      }
    }
    let late = channel.eventLoop.scheduleTask(in: .seconds(15)) { opened.fail(SshRefusal.unreachable) }
    defer { late.cancel() }
    _ = try await opened.futureResult.get()
    guard let session = wrapped.withLockedValue({ $0 }) else { throw SshRefusal.unreachable }
    return SshShell(channel: session, exit: exit)
  }

  #if canImport(Darwin)
    private static let aliveAfter = CInt(TCP_KEEPALIVE)
  #else
    private static let aliveAfter = CInt(TCP_KEEPIDLE)
  #endif

  /// As `ssh-keygen -l` writes it.
  static func fingerprint(_ key: NIOSSHPublicKey) -> String {
    let blob = String(openSSHPublicKey: key).split(separator: " ").dropFirst().first.flatMap { Data(base64Encoded: String($0)) } ?? Data()
    return "SHA256:" + Data(SHA256.hash(data: blob)).base64EncodedString().replacing("=", with: "")
  }
}

/// One terminal on a server. It ends with `hear`; what runs in tmux there goes on.
nonisolated struct SshShell: Sendable {
  fileprivate let channel: NIOAsyncChannel<SSHChannelData, SSHChannelData>
  fileprivate let exit: NIOLockedValueBox<Int?>

  /// Nil until the program ended, and when the line broke before it did.
  var exitCode: Int? { exit.withLockedValue { $0 } }

  func type(_ data: Data) async throws {
    try await channel.channel.writeAndFlush(SSHChannelData(type: .channel, data: .byteBuffer(ByteBuffer(bytes: data)))).get()
  }

  func resize(cols: Int, rows: Int) async throws {
    try await ask(
      SSHChannelRequestEvent.WindowChangeRequest(terminalCharacterWidth: cols, terminalRowHeight: rows, terminalPixelWidth: 0, terminalPixelHeight: 0)
    )
  }

  /// All that is said until the end, read no faster than `take` takes it.
  func hear(_ take: @escaping @Sendable (Data) async -> Void) async throws {
    try await channel.executeThenClose { inbound, _ in
      for try await part in inbound {
        guard part.type == .channel, case let .byteBuffer(buffer) = part.data else { continue }
        await take(Data(buffer.readableBytesView))
      }
    }
  }

  func close() { channel.channel.close(promise: nil) }

  fileprivate func ask(_ request: some Sendable) async throws {
    try await channel.channel.triggerUserOutboundEvent(request).get()
  }
}

/// Signs in with the phone's key and nothing else: no password is ever asked for or kept.
nonisolated private final class SshSignIn: NIOSSHClientUserAuthenticationDelegate {
  private let user: String
  private let key: NIOSSHPrivateKey
  private let signedIn: EventLoopPromise<Void>
  private var isOffered = false

  init(user: String, key: NIOSSHPrivateKey, signedIn: EventLoopPromise<Void>) {
    self.user = user
    self.key = key
    self.signedIn = signedIn
  }

  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor

  func nextAuthenticationType(
    availableMethods: NIOSSHAvailableUserAuthenticationMethods, nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
  ) {
    guard !isOffered, availableMethods.contains(.publicKey) else {
      signedIn.fail(SshRefusal.keyNotThere)
      nextChallengePromise.succeed(nil)
      return
    }
    isOffered = true
    nextChallengePromise.succeed(NIOSSHUserAuthenticationOffer(username: user, serviceName: "", offer: .privateKey(.init(privateKey: key))))
  }
}

nonisolated private final class SshHostCheck: NIOSSHClientServerAuthenticationDelegate {
  private let trusted: Set<String>
  private let signedIn: EventLoopPromise<Void>

  init(trusted: Set<String>, signedIn: EventLoopPromise<Void>) {
    self.trusted = trusted
    self.signedIn = signedIn
  }

  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor

  func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
    let seen = SshLine.fingerprint(hostKey)
    if trusted.contains(seen) { return validationCompletePromise.succeed() }
    let refusal: SshRefusal = trusted.isEmpty ? .newServer(seen) : .changedServer(seen)
    signedIn.fail(refusal)
    validationCompletePromise.fail(refusal)
  }
}

/// Says when the sign-in is through, or that it never will be.
nonisolated private final class SshDoor: ChannelInboundHandler, Sendable {
  typealias InboundIn = Any

  private let signedIn: EventLoopPromise<Void>

  init(signedIn: EventLoopPromise<Void>) { self.signedIn = signedIn }

  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    if event is UserAuthSuccessEvent { signedIn.succeed() }
    context.fireUserInboundEventTriggered(event)
  }

  func errorCaught(context: ChannelHandlerContext, error: any Error) {
    signedIn.fail(SshRefusal.unreachable)
    context.close(promise: nil)
  }

  func channelInactive(context: ChannelHandlerContext) {
    signedIn.fail(SshRefusal.unreachable)
    context.fireChannelInactive()
  }
}

/// Keeps the program's exit code, and shuts what the server would not start.
nonisolated private final class SshEnding: ChannelInboundHandler {
  typealias InboundIn = SSHChannelData

  private let exit: NIOLockedValueBox<Int?>

  init(exit: NIOLockedValueBox<Int?>) { self.exit = exit }

  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor

  func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
    switch event {
    case let status as SSHChannelRequestEvent.ExitStatus: exit.withLockedValue { $0 = status.exitStatus }
    case is ChannelFailureEvent: context.close(promise: nil)
    default: context.fireUserInboundEventTriggered(event)
    }
  }
}
