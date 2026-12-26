import Foundation

/// One message of the server's push contract (`rho/push.md`). Only `v` and
/// `type` are required; every other key is optional, and one of the wrong
/// type is left out rather than failing the message.
nonisolated struct PushMessage: Equatable, Sendable {
  struct Permission: Equatable, Sendable {
    var requestID: String
    var replySessionID: String
    var action: String?
    var resources: [String] = []
    var resourceCount: Int?
    var decisions: [String] = []
    var truncated = false
    /// A big thing (delete, send, publish, pay, another computer): its words.
    var message: String?
    var isBigThing = false
  }

  struct Option: Equatable, Sendable {
    var label: String
    var value: String?
    var description: String?
  }

  struct Field: Equatable, Sendable {
    var key: String
    var type: String
    var title: String?
    var description: String?
    var custom = false
    var options: [Option] = []
  }

  struct Form: Equatable, Sendable {
    var formID: String
    var replySessionID: String
    var fieldCount = 0
    var inlineReply = false
    var fields: [Field] = []
  }

  struct Turn: Equatable, Sendable {
    var outcome: String
    var text: String?
    var errorType: String?
    var errorMessage: String?
    var retryAfterMs: Int64?
    /// How many background jobs of each kind are still running.
    var background: [String: Int] = [:]
  }

  /// The person's own agent in another app asks something there.
  struct Agent: Equatable, Sendable {
    var harness: String?
    var reason: String?

    /// A link the agent's own app takes, where one is known. Opened as a
    /// universal link only: without the app, nothing opens but ours.
    var appURL: URL? {
      switch harness {
      case "claude": URL(string: "https://claude.ai/code/")
      case "codex": URL(string: "https://chatgpt.com/open-app")
      default: nil
      }
    }
  }

  var version: Int
  var type: String
  var id: String?
  var time: Int64 = 0
  var sessionID: String?
  var directory: String?
  var title: String?
  var body: String?
  /// A `clear`'s notifications to remove.
  var ids: [String] = []
  var permission: Permission?
  var form: Form?
  var turn: Turn?
  var agent: Agent?
  /// The `key` of the person's own terminal that needs them.
  var terminal: String?

  /// Nil when `text` isn't a push message at all.
  static func parse(_ text: String) -> PushMessage? {
    guard let bytes = text.data(using: .utf8),
          let root = try? JSONSerialization.jsonObject(with: bytes),
          let object = root as? [String: Any] else { return nil }
    guard let type = object.string("type"), let version = object.int("v") else { return nil }
    let data = object["data"] as? [String: Any]
    return PushMessage(
      version: version,
      type: type,
      id: object.string("id"),
      time: object.long("time") ?? 0,
      sessionID: object.string("sessionID").flatMap {
        NotificationCrypto.isValid(sessionID: $0) ? $0 : nil
      },
      directory: object.string("directory"),
      title: object.string("title"),
      body: object.string("body"),
      ids: object.strings("ids"),
      permission: type == "permission" ? data.flatMap(Permission.init(json:)) : nil,
      form: type == "form" ? data.flatMap(Form.init(json:)) : nil,
      turn: type == "turn" ? data.flatMap(Turn.init(json:)) : nil,
      agent: type == "agent" ? Agent(harness: data?.string("harness"), reason: data?.string("reason")) : nil,
      terminal: type == "terminal" ? data?.string("terminal") : nil
    )
  }
}

nonisolated private extension PushMessage.Permission {
  init?(json: [String: Any]) {
    guard let requestID = json.string("requestID"),
          let replySessionID = json.string("replySessionID"),
          NotificationCrypto.isValid(sessionID: replySessionID) else { return nil }
    self.requestID = requestID
    self.replySessionID = replySessionID
    action = json.string("action")
    resources = json.strings("resources")
    resourceCount = json.int("resourceCount")
    decisions = json.strings("decisions")
    truncated = json.boolean("truncated")
    message = json.string("message")
    isBigThing = json["guard"] != nil
  }
}

nonisolated private extension PushMessage.Option {
  init?(json: [String: Any]) {
    guard let label = json.string("label") else { return nil }
    self.label = label
    value = json.string("value")
    description = json.string("description")
  }
}

nonisolated private extension PushMessage.Field {
  init?(json: [String: Any]) {
    guard let key = json.string("key"), let type = json.string("type") else { return nil }
    self.key = key
    self.type = type
    title = json.string("title")
    description = json.string("description")
    custom = json.boolean("custom")
    options = (json["options"] as? [Any])?.compactMap {
      ($0 as? [String: Any]).flatMap(PushMessage.Option.init(json:))
    } ?? []
  }
}

nonisolated private extension PushMessage.Form {
  init?(json: [String: Any]) {
    guard let formID = json.string("formID"),
          let replySessionID = json.string("replySessionID"),
          NotificationCrypto.isValid(sessionID: replySessionID) else { return nil }
    let fields = (json["fields"] as? [Any])?.compactMap {
      ($0 as? [String: Any]).flatMap(PushMessage.Field.init(json:))
    } ?? []
    self.formID = formID
    self.replySessionID = replySessionID
    fieldCount = json.int("fieldCount") ?? fields.count
    inlineReply = json.boolean("inlineReply")
    self.fields = fields
  }
}

nonisolated private extension PushMessage.Turn {
  init?(json: [String: Any]) {
    guard let outcome = json.string("outcome") else { return nil }
    let error = json["error"] as? [String: Any]
    var background: [String: Int] = [:]
    for (kind, value) in json["background"] as? [String: Any] ?? [:] {
      guard let count = (value as? NSNumber).flatMap(integer),
            let number = Int(exactly: count), number > 0 else { continue }
      background[kind] = number
    }
    self.outcome = outcome
    text = json.string("text")
    errorType = error?.string("type")
    errorMessage = error?.string("message")
    retryAfterMs = error?.long("retryAfterMs")
    self.background = background
  }
}

nonisolated private extension [String: Any] {
  func string(_ key: String) -> String? { self[key] as? String }

  func int(_ key: String) -> Int? { long(key).flatMap { Int(exactly: $0) } }

  func long(_ key: String) -> Int64? { (self[key] as? NSNumber).flatMap(integer) }

  func boolean(_ key: String) -> Bool {
    guard let number = self[key] as? NSNumber, String(cString: number.objCType) == "c" else { return false }
    return number.boolValue
  }

  func strings(_ key: String) -> [String] {
    (self[key] as? [Any])?.compactMap { $0 as? String } ?? []
  }
}

/// JSONSerialization's numbers: a boolean is not an integer, and a decimal is
/// not one either, as the server never sends either for a count or a time.
nonisolated private func integer(_ number: NSNumber) -> Int64? {
  let type = String(cString: number.objCType)
  guard type != "c", type != "d", type != "f" else { return nil }
  return number.int64Value
}
