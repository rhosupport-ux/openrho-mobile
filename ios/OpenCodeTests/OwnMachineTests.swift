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
}
