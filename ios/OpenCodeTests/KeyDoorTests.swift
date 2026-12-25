import CryptoKit
import Foundation
import Testing
@testable import OpenCode

/// The phone's half of the key door. `values` are from the computer's own
/// code, with synthetic keys: both halves must agree on each.
struct KeyDoorTests {
  private let values = KeyDoorValues.decoded
  private var phone: KeyDoorKeys { KeyDoorKeys(privateKey: values.phone.privateKey) }
  private var computer: String { values.computer.publicKey }
  private let nonce = KeyDoor.random32()

  /// The computer, or a cloud that plays one, with the real maths.
  private func reveal(key: String? = nil, nonce: String? = nil) -> KeyDoor.Reveal {
    .init(computerKey: key ?? computer, computerNonce: nonce ?? self.nonce)
  }
  private func bound(_ reveal: KeyDoor.Reveal) throws -> KeyDoor.Commitment {
    try .init(commitment: #require(KeyDoor.commit(reveal.computerKey, reveal.computerNonce)))
  }
  private static func newKey() -> String {
    KeyDoor.encode(Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation)
  }

  @Test func theMathsIsTheComputers() throws {
    for pair in [values.computer, values.phone, values.once] {
      let key = try #require(KeyDoorKeys(privateKey: pair.privateKey).key)
      #expect(KeyDoor.encode(key.publicKey.rawRepresentation) == pair.publicKey)
    }
    #expect(KeyDoor.commit(computer, values.computerNonce) == values.commitment)
    let shown = reveal(nonce: values.computerNonce)
    let hello = KeyDoor.Hello(phoneKey: values.phone.publicKey, phoneNonce: values.phoneNonce, name: values.scan.name)
    #expect(KeyDoor.digits(shown, hello) == values.digits)
    #expect(KeyDoor.answer(shown, hello) == values.answer)
    for ask in values.asked {
      #expect(KeyDoor.asked(ask.method, ask.address, Data(ask.body.utf8)) == ask.text)
    }
    let code = try #require(KeyDoor.Scanned(scanned: values.scan.link))
    #expect(code.computerKey == computer)
    #expect(code.secret == values.scan.secret)
    #expect(KeyDoor.scanProof(code, hello) == values.scan.proof)
    #expect(KeyDoor.scanAnswer(code, hello) == values.scan.answer)
  }

  /// CryptoKit picks the one-time key itself, so the boxes are compared by opening them.
  @Test func bothHalvesSealTheSameWay() throws {
    let mine = try #require(KeyDoorKeys(privateKey: values.computer.privateKey).key)
    func open(_ box: KeyDoor.Box) throws -> String {
      let sender = try #require(KeyDoor.decode32(box.phoneKey))
      var recipient = try HPKE.Recipient(
        privateKey: mine, ciphersuite: KeyDoor.suite, info: KeyDoor.info,
        encapsulatedKey: #require(KeyDoor.decode32(box.enc)),
        authenticatedBy: Curve25519.KeyAgreement.PublicKey(rawRepresentation: sender)
      )
      let padded = box.data.replacing("-", with: "+").replacing("_", with: "/")
      let data = try #require(Data(base64Encoded: padded + String(repeating: "=", count: (4 - padded.count % 4) % 4)))
      return try String(decoding: recipient.open(data, authenticating: KeyDoor.bound(box)), as: UTF8.self)
    }
    for box in values.boxes {
      let sealed = KeyDoor.Box(
        phoneKey: values.phone.publicKey, door: values.door, at: values.at,
        action: box.action, provider: box.provider, enc: box.enc, data: box.data
      )
      #expect(try open(sealed) == box.text)
    }
    var known = phone
    known.computers = [computer]
    let lock = KeyDoor.Lock(computerKey: computer, door: values.door, at: values.at)
    let add = try #require(KeyDoor.seal(known, lock, .add(.openai, key: "sk-test-SYNTHETIC")))
    #expect(try open(add) == "sk-test-SYNTHETIC")
    #expect(add.action == "add" && add.provider == "openai" && add.phoneKey == values.phone.publicKey)
    let ask = values.asked[0]
    let proof = try #require(KeyDoor.seal(known, lock, .ask(method: ask.method, address: ask.address, body: Data())))
    #expect(try open(proof) == ask.text)
    #expect(proof.provider.isEmpty)
  }

  @Test func nothingIsSealedToAComputerThisPhoneWasNotLetInTo() {
    let lock = KeyDoor.Lock(computerKey: computer, door: values.door, at: 1)
    let add = KeyDoor.Request.add(.openai, key: "sk-test-SYNTHETIC")
    #expect(KeyDoor.seal(phone, lock, add) == nil)
    // The key a cloud puts in the lock's place, though the phone knows a computer.
    var known = phone
    known.computers = [computer]
    #expect(KeyDoor.seal(known, .init(computerKey: Self.newKey(), door: values.door, at: 1), add) == nil)
    // A key of small order gives no secret.
    let nothing = KeyDoor.encode(Data(count: 32))
    known.computers = [nothing]
    #expect(KeyDoor.seal(known, .init(computerKey: nothing, door: values.door, at: 1), add) == nil)
  }

  @Test func theComputersKeyIsKeptOnlyAfterItsFourDigits() throws {
    var opening = try #require(KeyDoor.Opening(keys: phone, name: "Phone"))
    #expect(opening.typed("0000") == .over, "before anything was shown")
    let reveal = reveal()
    let digits = try #require(try opening.digits(bound(reveal), reveal))
    #expect(digits.wholeMatch(of: /[0-9]{6}/) != nil)
    var claimed = reveal
    claimed.proof = KeyDoor.random32()
    #expect(opening.proven(by: claimed) == nil, "a phone that didn't scan takes no proof")
    let answer = try #require(KeyDoor.answer(reveal, opening.hello))
    var kept = phone
    kept.computers = [computer]
    #expect(opening.typed(answer) == .kept(kept))
    #expect(opening.typed(answer) == .over, "once")
  }

  @Test func threeWrongTriesThrowTheMeetingAway() throws {
    var opening = try #require(KeyDoor.Opening(keys: phone, name: "Phone"))
    let reveal = reveal()
    _ = try opening.digits(bound(reveal), reveal)
    let answer = try #require(KeyDoor.answer(reveal, opening.hello))
    let wrong = answer == "0000" ? "0001" : "0000"
    #expect(opening.typed(wrong) == .wrong(left: 2))
    #expect(opening.typed(wrong) == .wrong(left: 1))
    #expect(opening.typed(wrong) == .over)
    #expect(opening.typed(answer) == .over, "the right ones come too late")
  }

  @Test func aComputerThatChangesItsValuesShowsNoDigits() throws {
    var opening = try #require(KeyDoor.Opening(keys: phone, name: "Phone"))
    let promised = try bound(reveal())
    #expect(opening.digits(promised, reveal(nonce: KeyDoor.random32())) == nil)
    #expect(opening.digits(promised, reveal(key: Self.newKey())) == nil)
    #expect(opening.digits(promised, .init(computerKey: "short", computerNonce: "short")) == nil)
    #expect(opening.typed("0000") == .over)
  }

  @Test func aScannedCodeNeedsTheComputersProofAndKeepsTheKeyFromTheScreen() throws {
    let code = try #require(KeyDoor.Scanned(scanned: values.scan.link))
    let opening = try #require(KeyDoor.Opening(keys: phone, name: "Phone", code: code))
    // The cloud answers itself: nothing, a guess, the phone's own proof back.
    for proof in [nil, KeyDoor.random32(), opening.hello.proof] {
      var answer = reveal()
      answer.proof = proof
      #expect(opening.proven(by: answer) == nil)
    }
    var real = reveal(key: Self.newKey())
    real.proof = KeyDoor.scanAnswer(code, opening.hello)
    #expect(opening.proven(by: real)?.computers == [computer])
  }

  @Test(arguments: [("door", "pair"), ("openrho", "https"), ("&s=", "&t="), ("?k=", " ?k=")])
  func onlyTheDoorsOwnLinkIsACode(part: String, other: String) {
    #expect(KeyDoor.Scanned(scanned: values.scan.link.replacing(part, with: other)) == nil)
    #expect(KeyDoor.Scanned(scanned: values.scan.link + " ") == nil)
    #expect(KeyDoor.Scanned(scanned: String(values.scan.link.dropLast())) == nil)
  }

  /// The same words as the computer's `pushID` (rho key-door tests).
  @Test func eachComputerHasItsOwnPushID() {
    let a = String(repeating: "A", count: 43), b = String(repeating: "B", count: 43)
    #expect(KeyDoor.pushID(phoneKey: a, computerKey: b) == "d3d961d1-66a6-e962-a998-75a790e57a58")
    #expect(KeyDoor.pushID(phoneKey: a, computerKey: a) != KeyDoor.pushID(phoneKey: a, computerKey: b))
  }

  @Test func theKeysNeverPrint() {
    #expect(!"\(phone) \(String(reflecting: phone))".contains(phone.privateKey))
  }
}

/// `key-door.json`, the same file as in Android's tests.
private struct KeyDoorValues: Decodable {
  struct Pair: Decodable { var privateKey: String; var publicKey: String }
  struct Ask: Decodable { var method: String; var address: String; var body: String; var text: String }
  struct Box: Decodable { var action: String; var provider: String; var text: String; var enc: String; var data: String }
  struct Scan: Decodable { var link: String; var secret: String; var name: String; var proof: String; var answer: String }

  var computer: Pair
  var phone: Pair
  var once: Pair
  var computerNonce: String
  var phoneNonce: String
  var door: String
  var at: Int64
  var commitment: String
  var digits: String
  var answer: String
  var asked: [Ask]
  var boxes: [Box]
  var scan: Scan

  private final class Here {}
  static let decoded = try! JSONDecoder().decode(
    Self.self, from: Data(contentsOf: Bundle(for: Here.self).url(forResource: "key-door", withExtension: "json")!)
  )
}
