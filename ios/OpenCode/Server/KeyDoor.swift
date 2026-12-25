import CryptoKit
import Foundation

/// This phone's own key for the key door, and the public keys of the computers
/// it was let in to. The private key never leaves the phone: kept in the
/// keychain (`SharedKey.keyDoor`), never in a log.
nonisolated struct KeyDoorKeys: Equatable, Codable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
  var privateKey: String
  var computers: [String] = []

  static func fresh() -> Self { Self(privateKey: KeyDoor.encode(Curve25519.KeyAgreement.PrivateKey().rawRepresentation)) }

  /// Nil when what was saved isn't a key.
  var key: Curve25519.KeyAgreement.PrivateKey? {
    KeyDoor.decode32(privateKey).flatMap { try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: $0) }
  }

  var description: String { "KeyDoorKeys(computers: \(computers.count))" }
  var debugDescription: String { description }
}

/// The phone's half of the key door (the computer's: OpenRho
/// packages/core/src/rho/key-door.ts): how this phone adds an API key to a
/// computer, or picks which one it uses, through a relay that must be able to
/// do neither. The same contract as Android's `KeyDoor.kt`.
///
/// The first time, each side has to know the other without believing the
/// relay. A QR code on the computer's screen does it (`Scanned`, then
/// `Hello.proof` and the computer's own proof). Without a camera the phone
/// shows six digits, which the person types on the computer, and the computer
/// then shows four, which the person types here. Only after that is the
/// computer's key kept; a relay that says "you are in" counts for nothing.
nonisolated enum KeyDoor {
  /// The header a let-in phone sends its proof in: the sealed `.ask` as base64url JSON.
  static let askHeader = "x-openrho-ask"

  struct Commitment: Codable, Sendable { var commitment: String }
  struct Hello: Codable, Equatable, Sendable {
    var phoneKey: String
    var phoneNonce: String
    var name: String
    var proof: String?
  }
  struct Reveal: Codable, Equatable, Sendable {
    var computerKey: String
    var computerNonce: String
    var proof: String?
  }
  /// What to seal to: the computer's key, this run of its door, and its clock.
  struct Lock: Codable, Equatable, Sendable {
    var computerKey: String
    var door: String
    var at: Int64
  }
  struct Box: Codable, Equatable, Sendable {
    var phoneKey: String
    var door: String
    var at: Int64
    var action: String
    var provider: String
    var enc: String
    var data: String

    var header: String? { (try? JSONEncoder().encode(self)).map(KeyDoor.encode) }
  }

  /// The providers the door takes a key for.
  enum Provider: String, Sendable, CaseIterable { case openai, google }

  enum Request: Sendable {
    /// `key` is the API key itself: never in a log.
    case add(Provider, key: String)
    case pick(Provider, credentialID: String)
    /// Proof that this phone makes one exact request.
    case ask(method: String, address: String, body: Data)

    fileprivate var parts: (action: String, provider: String, text: String) {
      switch self {
      case let .add(provider, key): ("add", provider.rawValue, key)
      case let .pick(provider, id): ("pick", provider.rawValue, id)
      case let .ask(method, address, body): ("ask", "", asked(method, address, body))
      }
    }
  }

  /// What the computer's QR code says.
  struct Scanned: Equatable, Sendable {
    let computerKey: String
    let secret: String

    /// Only for text from the phone's own scanner, never for a link the phone
    /// was asked to open: a link somebody sent could name another computer.
    init?(scanned text: String) {
      guard let match = text.wholeMatch(of: /openrho:\/\/door\?k=([A-Za-z0-9_-]{43})&s=([A-Za-z0-9_-]{43})/),
        decode32(String(match.1)) != nil, decode32(String(match.2)) != nil
      else { return nil }
      computerKey = String(match.1)
      secret = String(match.2)
    }
  }

  enum Typed: Equatable, Sendable {
    /// Save these: the computer is known now.
    case kept(KeyDoorKeys)
    case wrong(left: Int)
    /// Everything of this meeting is thrown away: start again.
    case over
  }

  /// One first meeting with a computer, on this phone's side.
  struct Opening: Equatable, Sendable {
    let hello: Hello
    private let keys: KeyDoorKeys
    private let code: Scanned?
    private var answer: String?
    private var computerKey: String?
    private var tries = 0

    init?(keys: KeyDoorKeys, name: String, code: Scanned? = nil) {
      guard let key = keys.key else { return nil }
      var hello = Hello(phoneKey: encode(key.publicKey.rawRepresentation), phoneNonce: random32(), name: name)
      if let code { hello.proof = scanProof(code, hello) }
      self.hello = hello
      self.keys = keys
      self.code = code
    }

    /// The keys to save, or nil when the computer that answered isn't the one
    /// whose screen was read. The key is the screen's, not the wire's.
    func proven(by reveal: Reveal) -> KeyDoorKeys? {
      guard let code, let proof = reveal.proof, same(proof, scanAnswer(code, hello)) else { return nil }
      return keep(code.computerKey)
    }

    /// The six digits to show; nil when the computer's values aren't the ones it was bound to.
    mutating func digits(_ commitment: Commitment, _ reveal: Reveal) -> String? {
      guard let bound = commit(reveal.computerKey, reveal.computerNonce), same(bound, commitment.commitment),
        let digits = KeyDoor.digits(reveal, hello), let answer = KeyDoor.answer(reveal, hello)
      else { return nil }
      self.answer = answer
      computerKey = reveal.computerKey
      return digits
    }

    /// The four digits the computer shows. The third wrong try is the last.
    mutating func typed(_ text: String) -> Typed {
      guard let answer, let computerKey else { return .over }
      if same(text, answer) {
        forget()
        return .kept(keep(computerKey))
      }
      tries += 1
      if tries < 3 { return .wrong(left: 3 - tries) }
      forget()
      return .over
    }

    private mutating func forget() {
      answer = nil
      computerKey = nil
    }

    private func keep(_ computer: String) -> KeyDoorKeys {
      var keys = keys
      keys.computers.removeAll { $0 == computer }
      keys.computers.append(computer)
      return keys
    }
  }

  static let suite = HPKE.Ciphersuite(kem: .Curve25519_HKDF_SHA256, kdf: .HKDF_SHA256, aead: .AES_GCM_128)
  static let info = Data("OpenRho key door v1".utf8)

  /// Seals `request` for the computer behind `lock`; nil when this phone doesn't know that computer.
  static func seal(_ keys: KeyDoorKeys, _ lock: Lock, _ request: Request) -> Box? {
    guard keys.computers.contains(lock.computerKey), let key = keys.key, let computer = decode32(lock.computerKey),
      let recipient = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: computer),
      // A key of small order gives everybody the same secret (RFC 9180, 7.1.4); the library lets it pass.
      let secret = try? key.sharedSecretFromKeyAgreement(with: recipient), secret.withUnsafeBytes({ $0.contains { $0 != 0 } })
    else { return nil }
    let (action, provider, text) = request.parts
    var box = Box(
      phoneKey: encode(key.publicKey.rawRepresentation), door: lock.door, at: lock.at,
      action: action, provider: provider, enc: "", data: ""
    )
    guard
      var sender = try? HPKE.Sender(recipientKey: recipient, ciphersuite: suite, info: info, authenticatedBy: key),
      let sealed = try? sender.seal(Data(text.utf8), authenticating: bound(box))
    else { return nil }
    box.enc = encode(sender.encapsulatedKey)
    box.data = encode(sealed)
    return box
  }

  /// Everything of a box but its secret, tied to it.
  static func bound(_ box: Box) -> Data {
    Data([box.door, String(box.at), box.action, box.provider, box.phoneKey].joined(separator: "\n").utf8)
  }

  /// The one id under which a computer that let this phone in sends it notices: worked out from both keys, so a phone
  /// from away can name no other phone's, and each computer has its own (the computer's: `pushID`).
  static func pushID(phoneKey: String, computerKey: String) -> String {
    let hex = SHA256.hash(data: Data("OpenRho push id v1\n\(phoneKey)\n\(computerKey)".utf8)).prefix(16)
      .map { String(format: "%02x", $0) }.joined()
    return [0..<8, 8..<12, 12..<16, 16..<20, 20..<32]
      .map { hex.dropFirst($0.lowerBound).prefix($0.count) }.joined(separator: "-")
  }

  static func asked(_ method: String, _ address: String, _ body: Data) -> String {
    "\(method) \(address)\n\(encode(Data(SHA256.hash(data: body))))"
  }

  static func commit(_ computerKey: String, _ computerNonce: String) -> String? {
    hash("OpenRho key door commitment v1", [computerKey, computerNonce]).map(encode)
  }

  static func digits(_ reveal: Reveal, _ hello: Hello) -> String? { number("OpenRho key door digits v1", 6, reveal, hello) }
  static func answer(_ reveal: Reveal, _ hello: Hello) -> String? { number("OpenRho key door answer v1", 4, reveal, hello) }

  /// Digits both sides work out. Every part has a fixed length, so no two sets of values read the same.
  private static func number(_ label: String, _ length: Int, _ reveal: Reveal, _ hello: Hello) -> String? {
    guard let hash = hash(label, [reveal.computerKey, reveal.computerNonce, hello.phoneKey, hello.phoneNonce]) else { return nil }
    let value = hash.prefix(8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    let digits = String(value % (0..<length).reduce(UInt64(1)) { power, _ in power * 10 })
    return String(repeating: "0", count: length - digits.count) + digits
  }

  private static func hash(_ label: String, _ values: [String]) -> Data? {
    var hash = SHA256()
    hash.update(data: Data(label.utf8))
    for value in values {
      guard let bytes = decode32(value) else { return nil }
      hash.update(data: bytes)
    }
    return Data(hash.finalize())
  }

  /// This phone read the computer's screen.
  static func scanProof(_ code: Scanned, _ hello: Hello) -> String { mac("OpenRho key door scan v1", code, hello) }
  /// And this is the computer whose screen it read, which has let it in.
  static func scanAnswer(_ code: Scanned, _ hello: Hello) -> String { mac("OpenRho key door scan answer v1", code, hello) }

  private static func mac(_ label: String, _ code: Scanned, _ hello: Hello) -> String {
    var mac = HMAC<SHA256>(key: SymmetricKey(data: decode32(code.secret) ?? Data()))
    mac.update(data: Data(label.utf8))
    for value in [code.computerKey, hello.phoneKey, hello.phoneNonce] { mac.update(data: decode32(value) ?? Data()) }
    mac.update(data: Data(SHA256.hash(data: Data(hello.name.utf8))))
    return encode(Data(mac.finalize()))
  }

  static func encode(_ data: Data) -> String {
    data.base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "")
  }

  /// Exactly 32 bytes in their one base64url spelling, or nil.
  static func decode32(_ text: String) -> Data? {
    guard text.utf8.count == 43 else { return nil }
    let data = Data(base64Encoded: text.replacing("-", with: "+").replacing("_", with: "/") + "=")
    return data.flatMap { $0.count == 32 && encode($0) == text ? $0 : nil }
  }

  static func random32() -> String { encode(SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }) }

  /// In the same time wherever they differ.
  private static func same(_ one: String, _ other: String) -> Bool {
    let (one, other) = (Array(one.utf8), Array(other.utf8))
    return one.count == other.count && zip(one, other).reduce(UInt8(0)) { $0 | ($1.0 ^ $1.1) } == 0
  }
}

/// A scanned link's secret never prints: not in a log, an error, or a state dump.
extension KeyDoor.Scanned: CustomStringConvertible {
  var description: String { "KeyDoor.Scanned" }
}

/// The meeting's keys and answer never print: not in a log, an error, or a state dump.
extension KeyDoor.Opening: CustomStringConvertible {
  var description: String { "KeyDoor.Opening" }
}
