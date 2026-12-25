import CryptoKit
import Foundation
import NIOSSH
import Sharing

/// A private key the person brought along for a machine, without a passphrase. Android: SshKey.kt.
nonisolated enum GivenKey {
  enum Refused: Error { case unreadable, hasPassphrase, isRSA }

  static func read(_ text: String) throws(Refused) -> NIOSSHPrivateKey {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard text.contains("PRIVATE KEY-----") else { throw .unreadable }
    if text.hasPrefix("-----BEGIN OPENSSH PRIVATE KEY-----") { return try openSSH(text) }
    if text.contains("ENCRYPTED") { throw .hasPassphrase }
    if text.hasPrefix("-----BEGIN RSA PRIVATE KEY-----") { throw .isRSA }
    if let key = try? P256.Signing.PrivateKey(pemRepresentation: text) { return NIOSSHPrivateKey(p256Key: key) }
    if let key = try? P384.Signing.PrivateKey(pemRepresentation: text) { return NIOSSHPrivateKey(p384Key: key) }
    if let key = try? P521.Signing.PrivateKey(pemRepresentation: text) { return NIOSSHPrivateKey(p521Key: key) }
    throw .unreadable
  }

  /// `ssh-keygen`'s own format (OpenSSH, PROTOCOL.key).
  private static func openSSH(_ text: String) throws(Refused) -> NIOSSHPrivateKey {
    let body = text.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("-----") }.joined()
    guard let data = Data(base64Encoded: body.filter { !$0.isWhitespace }) else { throw .unreadable }
    var file = Fields(data)
    guard file.take(15) == Data("openssh-key-v1\0".utf8), let cipher = file.field() else { throw .unreadable }
    guard cipher == Data("none".utf8) else { throw .hasPassphrase }
    guard file.field() != nil, file.field() != nil, file.number() == 1, file.field() != nil, let secret = file.field() else {
      throw .unreadable
    }
    var fields = Fields(secret)
    guard let check = fields.number(), check == fields.number(), let kind = fields.field() else { throw .unreadable }
    switch String(decoding: kind, as: UTF8.self) {
    case "ssh-ed25519":
      guard fields.field() != nil, let pair = fields.field(), pair.count == 64,
            let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: pair.prefix(32)) else { throw .unreadable }
      return NIOSSHPrivateKey(ed25519Key: key)
    case "ecdsa-sha2-nistp256":
      guard let raw = fields.scalar(32), let key = try? P256.Signing.PrivateKey(rawRepresentation: raw) else { throw .unreadable }
      return NIOSSHPrivateKey(p256Key: key)
    case "ecdsa-sha2-nistp384":
      guard let raw = fields.scalar(48), let key = try? P384.Signing.PrivateKey(rawRepresentation: raw) else { throw .unreadable }
      return NIOSSHPrivateKey(p384Key: key)
    case "ecdsa-sha2-nistp521":
      guard let raw = fields.scalar(66), let key = try? P521.Signing.PrivateKey(rawRepresentation: raw) else { throw .unreadable }
      return NIOSSHPrivateKey(p521Key: key)
    case "ssh-rsa": throw .isRSA
    default: throw .unreadable
    }
  }

  /// Lengths before contents, as ssh writes everything.
  private nonisolated struct Fields {
    private var rest: Data

    init(_ data: Data) { rest = data }

    mutating func take(_ count: Int) -> Data? {
      guard count >= 0, count <= rest.count else { return nil }
      defer { rest = Data(rest.dropFirst(count)) }
      return Data(rest.prefix(count))
    }

    mutating func number() -> Int? { take(4)?.reduce(0) { $0 << 8 | Int($1) } }

    mutating func field() -> Data? { number().flatMap { take($0) } }

    /// After the curve's name and the public point: the secret number, as long as the curve wants it.
    mutating func scalar(_ length: Int) -> Data? {
      guard field() != nil, field() != nil, let number = field() else { return nil }
      let digits = Data(number.drop { $0 == 0 })
      return digits.count > length ? nil : Data(count: length - digits.count) + digits
    }
  }
}

/// A private key on its way to the keychain. It prints as nothing, so no log can hold it.
nonisolated struct BroughtKey: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  let text: String
  var description: String { "BroughtKey" }
  var debugDescription: String { description }
  var customMirror: Mirror { Mirror(self, children: []) }
}

extension SharedKey where Self == KeychainKey<[String: String]>.Default {
  /// Private keys the person brought for a machine, by its ID; the others use the iPhone's own.
  nonisolated static var givenKeys: Self { Self[.keychain("terminals-given-keys"), default: [:]] }
}
