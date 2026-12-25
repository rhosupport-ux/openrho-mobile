import CryptoKit
import Foundation
import NIOSSH
import Testing
@testable import OpenCode

/// A machine reached by ssh: its address, this iPhone's key and what its tmux answers. Android: OwnMachineTests.kt.
struct OwnMachineTests {
  private func read(_ address: String, user: String = "me") -> String? {
    OwnMachine(name: "", address: address, user: user).map { "\($0.user) \($0.host) \($0.port)" }
  }

  @Test func anAddressIsReadHoweverItIsWritten() {
    #expect(read("shop.example") == "me shop.example 22")
    #expect(read(" 192.168.1.20:2222 ") == "me 192.168.1.20 2222")
    #expect(read("root@shop", user: "") == "root shop 22")
    #expect(read("ssh://root@shop:2200") == "root shop 2200")
    #expect(read("fd7a::1") == "me fd7a::1 22")
    #expect(read("[fd7a::1]:2222") == "me fd7a::1 2222")
    for wrong in ["", "two words", "shop:0", "shop:70000", "shop:port", "-oProxyCommand=x", "http://shop", "shop/path"] {
      #expect(read(wrong) == nil, "\(wrong)")
    }
    #expect(read("shop", user: "") == nil)
    #expect(read("shop", user: "-l") == nil)
  }

  @Test func aMachineStandsAsAComputerOfItsOwn() throws {
    var machine = try #require(OwnMachine(name: "Shop", address: "fd7a::1", user: "me"))
    #expect(machine.server.isOwnMachine)
    #expect(machine.server.displayName == "Shop")
    let id = machine.id
    machine.trusted = "SHA256:x"
    #expect(machine.id == id)
  }

  @Test func theKeyIsMadeOnceAndIsOneLine() throws {
    let keychain = KeychainStorage.inMemory()
    let line = try PhoneKey.line(PhoneKey.load(from: keychain))
    #expect(line.wholeMatch(of: /ecdsa-sha2-nistp256 AAAAE2VjZHNh[A-Za-z0-9+\/=]+ openrho-iphone/) != nil)
    #expect(try PhoneKey.line(PhoneKey.load(from: keychain)) == line)
    #expect(try PhoneKey.line(PhoneKey.load(from: .inMemory())) != line)
    #expect(KeychainStorage.live(service: "x").isThisDeviceOnly(PhoneKey.keychainKey))
  }

  @Test func aListIsReadWithOddNamesAndEmptyScreens() throws {
    let said =
      "ready\n\u{1e}@0\t0\tbash\t0\tbash\t/home/me\t0\t1000\t0\n\u{1e}@7\tmy work\ta:b.c\t2\tnode\t/srv\t1\t990\t0\nhello\n\nwörld 你好\n"
      + "\u{1e}@7\tother\ta:b.c\t0\tnode\t/srv\t1\t990\t0\n\u{1d}1002\n"
    let list = try #require(SshScripts.listing(said))
    #expect(list.terminals.map(\.key) == ["tmux:0:@0", "tmux:my work:@7"])
    #expect(list.terminals.map(\.state) == [.working, .needsYou])
    #expect(list.terminals.last?.lines.prefix(3) == ["hello", "", "wörld 你好"])
    #expect(SshScripts.listing("missing\n")?.tmux == "missing")
    #expect(SshScripts.listing("This account is currently not available.\n") == nil)
    #expect(SshScripts.opened("missing\n") == nil)
  }

  @Test func aWindowIsNamedByNumberOnly() {
    #expect(SshScripts.attach("@1'; rm x; '", viewer: "v", TerminalSize(cols: 80, rows: 24)) == nil)
  }

  /// A key as `ssh-keygen` writes it, made for this test alone.
  private func made(cipher: String = "none") -> (text: String, key: Curve25519.Signing.PrivateKey) {
    let key = Curve25519.Signing.PrivateKey()
    let point = key.publicKey.rawRepresentation
    func number(_ value: Int) -> Data { Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }) }
    func field(_ data: Data) -> Data { number(data.count) + data }
    func field(_ text: String) -> Data { field(Data(text.utf8)) }
    let secret = number(7) + number(7) + field("ssh-ed25519") + field(point) + field(key.rawRepresentation + point) + field("test") + Data([1, 2, 3])
    var file = Data("openssh-key-v1\0".utf8) + field(cipher) + field("none") + field("") + number(1)
    file += field(field("ssh-ed25519") + field(point)) + field(secret)
    let body = file.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
    return ("-----BEGIN OPENSSH PRIVATE KEY-----\n\(body)\n-----END OPENSSH PRIVATE KEY-----\n", key)
  }

  @Test func aKeyThePersonHasIsReadOrRefusedWithTheReason() throws {
    func refusal(_ text: String) -> GivenKey.Refused? {
      do throws(GivenKey.Refused) { _ = try GivenKey.read(text) } catch { return error }
      return nil
    }
    let given = made()
    let read = try GivenKey.read("\n " + given.text)
    #expect(read.publicKey == NIOSSHPrivateKey(ed25519Key: given.key).publicKey)
    let pem = P384.Signing.PrivateKey()
    #expect(try GivenKey.read(pem.pemRepresentation).publicKey == NIOSSHPrivateKey(p384Key: pem).publicKey)
    #expect(refusal(made(cipher: "aes256-ctr").text) == .hasPassphrase)
    #expect(refusal("-----BEGIN RSA PRIVATE KEY-----\nAAAA\n-----END RSA PRIVATE KEY-----") == .isRSA)
    #expect(refusal(String(given.text.prefix(200))) == .unreadable)
    #expect(refusal("") == .unreadable)
    #expect("\(TerminalsFeature.Action.machineAdded(try #require(OwnMachine(name: "", address: "shop", user: "me")), BroughtKey(text: given.text)))".contains(given.text) == false)
  }
}
