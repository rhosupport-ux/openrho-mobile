import ComposableArchitecture
import Foundation
import PhoneMail
import Testing
@testable import OpenCode

/// The page, the notice and the way in from a notice. Reading a mailbox is tested in the package (PhoneMailTests there).
@MainActor
struct PhoneMailPageTests {
  private func item(_ id: String, matters: Bool?, sender: String = "Marta", subject: String = "The quote") -> PhoneMailItem {
    PhoneMailItem(box: "b", id: id, sender: sender, address: "m@example.com", subject: subject, at: .distantPast, matters: matters, line: "She asks for money.")
  }

  private let box = PhoneMailbox(id: "b", address: "me@gmail.com", host: "imap.gmail.com")

  // MARK: The notice

  @Test func theNoticeShowsTheMailItselfAndNeverTheModelsLine() throws {
    let one = try #require(PhoneMailNotice.words(PhoneMailNews(matter: [item("1", matters: true)]), hidden: false))
    #expect(one == .init(title: "Marta", body: "The quote"))
    let two = try #require(PhoneMailNotice.words(PhoneMailNews(matter: [item("1", matters: true), item("2", matters: true)], unsorted: 3), hidden: false))
    #expect(two == .init(title: "2 mails need you", body: "Marta: The quote\nMarta: The quote"))
  }

  @Test func hiddenWordsStayHiddenAndNothingNewIsNoNotice() {
    #expect(PhoneMailNotice.words(PhoneMailNews(matter: [item("1", matters: true)]), hidden: true) == .init(title: "1 mail needs you", body: ""))
    #expect(PhoneMailNotice.words(PhoneMailNews(), hidden: false) == nil)
    #expect(PhoneMailNotice.words(PhoneMailNews(unsorted: 3), hidden: false)?.title == "3 new mails")
  }

  @Test func theNoticeOpensThePageWithoutAServer() async {
    let store = TestStore(initialState: AppFeature.State()) { AppFeature() }
    store.exhaustivity = .off
    await store.send(.systemActionReceived(SystemAction(destination: .mail))) { $0.isMailShown = true }
  }

  // MARK: The page

  @Test func theServerIsAskedOnlyForACompanyWeDontKnow() {
    var state = PhoneMailFeature.State()
    state.address = "me@gmail.com "
    #expect(!state.asksServer && !state.canAdd)
    state.password = "abcd"
    #expect(state.canAdd && state.server == ("imap.gmail.com", 993))
    state.address = "me@hotmail.com"
    #expect(!state.takesPassword && !state.canAdd)
    state.address = "me@rho.example"
    #expect(state.asksServer && !state.canAdd)
    state.host = "https://mail.rho.example"
    #expect(!state.canAdd)
    state.host = " mail.rho.example"
    #expect(state.canAdd && state.server == ("mail.rho.example", 993))
    state.port = "70000"
    #expect(!state.canAdd)
  }

  @Test func aNewMailboxIsSortedAtOnceAndThePasswordIsForgotten() async {
    let added = LockIsolated<[String]>([])
    var state = PhoneMailFeature.State()
    state.address = "me@gmail.com"
    state.password = "abcd efgh"
    let store = TestStore(initialState: state) { PhoneMailFeature() } withDependencies: {
      $0.phoneMail.add = { address, _, host, port in
        added.withValue { $0.append("\(address) \(host) \(port)") }
        return nil
      }
      $0.phoneMail.sort = { added.withValue { $0.append("sorted") } }
    }
    await store.send(.addTapped) { $0.working = .adding }
    await store.receive(.added(nil)) {
      $0.address = ""
      $0.password = ""
      $0.working = .checking
    }
    await store.receive(.checked) { $0.working = nil }
    #expect(added.value == ["me@gmail.com imap.gmail.com 993", "sorted"])
  }

  @Test func aWrongPasswordKeepsWhatWasTyped() async {
    var state = PhoneMailFeature.State()
    state.address = "me@gmail.com"
    state.password = "abcd"
    let store = TestStore(initialState: state) { PhoneMailFeature() } withDependencies: {
      $0.phoneMail.add = { _, _, _, _ in "Gmail didn’t take it." }
    }
    await store.send(.addTapped) { $0.working = .adding }
    await store.receive(.added("Gmail didn’t take it.")) {
      $0.working = nil
      $0.problem = "Gmail didn’t take it."
    }
  }

  @Test func cancelStopsALookAndLeavingForgetsThePassword() async {
    var state = PhoneMailFeature.State()
    state.mail = PhoneMail(boxes: [box])
    state.password = "abcd"
    let store = TestStore(initialState: state) { PhoneMailFeature() } withDependencies: {
      $0.phoneMail.check = { try? await Task.sleep(for: .seconds(60)) }
    }
    await store.send(.checkTapped) { $0.working = .checking }
    await store.send(.cancelTapped) { $0.working = nil }
    await store.send(.checkTapped) { $0.working = .checking }
    await store.send(.disappeared) {
      $0.working = nil
      $0.password = ""
    }
  }

  @Test func removingAsksFirst() async {
    let removed = LockIsolated<[String]>([])
    var state = PhoneMailFeature.State()
    state.mail = PhoneMail(boxes: [box])
    let store = TestStore(initialState: state) { PhoneMailFeature() } withDependencies: {
      $0.phoneMail.remove = { id in removed.withValue { $0.append(id) } }
    }
    await store.send(.removeTapped("b")) { $0.confirmingRemove = self.box }
    await store.send(.removeCancelled) { $0.confirmingRemove = nil }
    #expect(removed.value.isEmpty)
    await store.send(.removeTapped("b")) { $0.confirmingRemove = self.box }
    await store.send(.removeConfirmed) { $0.confirmingRemove = nil }
    await store.finish()
    #expect(removed.value == ["b"])
  }
}
