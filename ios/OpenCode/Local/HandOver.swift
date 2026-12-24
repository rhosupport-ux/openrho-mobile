import Foundation
import Sharing
import SwiftUI

/// "Continue on My Mac": a chat with the phone's own model goes on at a paired computer.
///
/// The computer gets a copy with everything said so far and answers with its own model from the next message on.
/// The chat on the phone stays, and can be handed over again later.
nonisolated enum HandOver {
  /// Sends the chat and opens it there. What went wrong is said in the chat itself.
  static func run(_ id: String, to computer: OpenCodeServer) async {
    do throws(OpenCodeClientError) {
      let network = OpenCodeClient.network
      guard let directory = await network.defaultDirectory(computer) else {
        throw OpenCodeClientError(message: "\(computer.friendlyName) didn’t answer.")
      }
      let copy = HandOverCopy(try await ThisPhone.server.whole(id), directory: directory)
      try await OpenCodeClient.requestImportSession(computer, body: copy.body)
      SystemActionInbox.shared.post(SystemAction(serverKey: SessionDirectory.serverKey(for: computer.persistenceID), destination: .session(copy.id)))
    } catch {
      let old = error.statusCode == 404 || error.isUnsupported
      try? await ThisPhone.server.note(id, old
        ? "\(computer.friendlyName) can’t take over a chat yet. Update OpenRho there."
        : "Couldn’t hand this chat to \(computer.friendlyName). \(error.message)")
    }
  }
}

/// The chat as `POST /api/experimental/session/import` takes it. Every copy has identifiers of its own: a computer refuses one it knows.
nonisolated struct HandOverCopy {
  let id: String
  let body: OpenCodeJSONValue

  init(_ chat: LocalServer.Chat, directory: String, now: Date = Date(), newID: (String) -> String = HandOverCopy.newID) {
    id = newID("ses_")
    let place = OpenCodeJSONValue.object(["directory": .string(directory)])
    // The phone keeps no time for each message; the computer sorts by it, so they stand one millisecond apart.
    let end = (now.timeIntervalSince1970 * 1_000).rounded(.down)
    let start = end - Double(chat.messages.count)
    let messages = chat.messages.enumerated().compactMap { index, message in
      Self.message(message, id: newID("msg_"), at: start + Double(index), model: chat.session.model)
    }
    body = .object([
      "info": .object([
        "id": .string(id), "title": .string(chat.session.title), "projectID": .string(LocalServer.project.id), "cost": .number(0),
        "tokens": .object([
          "input": .number(0), "output": .number(0), "reasoning": .number(0),
          "cache": .object(["read": .number(0), "write": .number(0)]),
        ]),
        "time": .object(["created": .number(start), "updated": .number(end)]),
        "location": place,
      ]),
      "messages": .array(messages),
      "location": place,
    ])
  }

  private static func message(_ message: LocalServer.Message, id: String, at time: Double, model: OpenCodeModelRef?) -> OpenCodeJSONValue? {
    switch message.body {
    case let .person(text):
      return .object(["id": .string(id), "type": .string("user"), "text": .string(text), "time": .object(["created": .number(time)])])
    case let .answer(parts):
      let content = parts.compactMap { part(of: $0, at: time) }
      guard !content.isEmpty else { return nil }
      return .object([
        "id": .string(id), "type": .string("assistant"), "agent": .string("build"),
        "model": .object(["id": .string(model?.id ?? "phone"), "providerID": .string(ThisPhone.providerID)]),
        "content": .array(content), "time": .object(["created": .number(time), "completed": .number(time)]),
      ])
    }
  }

  /// A tool that didn’t finish has nothing to tell the next model.
  private static func part(of part: LocalServer.Message.Part, at time: Double) -> OpenCodeJSONValue? {
    switch part {
    case let .text(text): return .object(["type": .string("text"), "text": .string(text)])
    case let .tool(call):
      guard call.status == .completed else { return nil }
      let input = if case .object = call.input { call.input } else { OpenCodeJSONValue.object([:]) }
      return .object([
        "type": .string("tool"), "id": .string(call.callID), "name": .string(call.name),
        "state": .object([
          "status": .string("completed"), "input": input,
          "content": .array([.object(["type": .string("text"), "text": .string(call.output.joined(separator: "\n"))])]),
        ]),
        "time": .object(["created": .number(time), "ran": .number(time), "completed": .number(time)]),
      ])
    }
  }

  static func newID(_ kind: String) -> String { kind + UUID().uuidString.replacing("-", with: "").lowercased() }
}

nonisolated extension OpenCodeClient {
  @concurrent
  static func requestImportSession(_ server: OpenCodeServer, body: OpenCodeJSONValue) async throws(OpenCodeClientError) {
    // The computer refuses an identifier it has, so a repeat can't make a second copy.
    _ = try await perform(
      path: "/api/experimental/session/import", method: "POST", body: encodedBody(body), timeout: 60, idempotency: .unsafe, server: server
    )
  }
}

/// The paired computers in the chat's menu; nothing while there is none.
struct HandOverMenu: View {
  let sessionID: String
  @Shared(.savedServers) private var servers

  var body: some View {
    let computers = servers.filter { !$0.isThisPhone }
    if computers.count == 1, let only = computers.first {
      Button("Continue on \(only.friendlyName)", systemImage: "desktopcomputer") { hand(to: only) }
        .accessibilityIdentifier("session-menu-hand-over")
    } else if !computers.isEmpty {
      Menu("Continue on a Computer", systemImage: "desktopcomputer") {
        ForEach(computers, id: \.persistenceID) { computer in
          Button(computer.friendlyName) { hand(to: computer) }
        }
      }
      .accessibilityIdentifier("session-menu-hand-over")
    }
  }

  private func hand(to computer: OpenCodeServer) { Task { await HandOver.run(sessionID, to: computer) } }
}
