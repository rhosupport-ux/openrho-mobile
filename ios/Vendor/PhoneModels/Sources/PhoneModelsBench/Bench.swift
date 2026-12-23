import CryptoKit
import Foundation
import PhoneModels

public struct BenchModel: Sendable {
  public let name, repo, file, sha256: String
  /// For models that think unless told not to.
  public let prefill: String?

  public static let small = BenchModel(
    name: "Qwen3.5-2B", repo: "unsloth/Qwen3.5-2B-GGUF", file: "Qwen3.5-2B-Q4_K_M.gguf",
    sha256: "aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223", prefill: "<think>\n\n</think>\n\n")
  public static let big = BenchModel(
    name: "Qwen3.5-4B", repo: "unsloth/Qwen3.5-4B-GGUF", file: "Qwen3.5-4B-Q4_K_M.gguf",
    sha256: "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4", prefill: "<think>\n\n</think>\n\n")
}

public enum BenchError: Error { case badDownload(Int), wrongHash, noAnswer }

/// One line per result, so the numbers survive a test run that iOS ends early.
public func say(_ line: String) {
  print("SPIKE|\(line)")
  fflush(stdout)
}

private func gb(_ bytes: Int?) -> String { bytes.map { String(format: "%.2f", Double($0) / 1e9) } ?? "?" }
private func n(_ x: Double) -> String { String(format: "%.1f", x) }

public func heat() -> String {
  switch ProcessInfo.processInfo.thermalState {
  case .nominal: "cool"
  case .fair: "warm"
  case .serious: "hot"
  case .critical: "too hot"
  @unknown default: "?"
  }
}

public func fetch(_ model: BenchModel) async throws -> URL {
  let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
  let target = folder.appending(path: model.file)
  if !FileManager.default.fileExists(atPath: target.path) {
    let start = Date()
    let (temporary, response) = try await URLSession.shared.download(from: URL(string: "https://huggingface.co/\(model.repo)/resolve/main/\(model.file)")!)
    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard status == 200 else { throw BenchError.badDownload(status) }
    try FileManager.default.moveItem(at: temporary, to: target)
    say("\(model.name)|downloaded in \(n(Date().timeIntervalSince(start))) s")
  }
  let handle = try FileHandle(forReadingFrom: target)
  defer { try? handle.close() }
  var hash = SHA256()
  while let part = try autoreleasepool(invoking: { try handle.read(upToCount: 4 << 20) }), !part.isEmpty { hash.update(data: part) }
  guard hash.finalize().map({ String(format: "%02x", $0) }).joined() == model.sha256 else {
    try FileManager.default.removeItem(at: target)
    throw BenchError.wrongHash
  }
  return target
}

/// Watches memory ten times a second while something runs.
private final class Watch: @unchecked Sendable {
  private let lock = NSLock()
  private var most = 0
  private var least = Int.max
  private var timer: DispatchSourceTimer?

  init() {
    let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
    timer.schedule(deadline: .now(), repeating: 0.1)
    timer.setEventHandler { [weak self] in self?.look() }
    timer.resume()
    self.timer = timer
  }

  private func look() {
    let used = PhoneMemory.used
    let left = PhoneMemory.left
    lock.withLock {
      most = max(most, used)
      if let left { least = min(least, left) }
    }
  }

  func stop() -> String {
    timer?.cancel()
    return lock.withLock { "most used \(gb(most)) GB|least left \(gb(least == .max ? nil : least)) GB" }
  }
}

private let mail = """
From: Marta Oduya
Subject: Quote for the 40 brackets?

Hi, we talked at the fair last week. We'd like 40 of the wall brackets in black PETG, the version with the wider lip. Can you send me a price and tell me whether they can be here by January 9? Our installer starts on the 12th, so after that it doesn't help us anymore. Thanks, Marta
"""

@discardableResult
private func answer(_ chat: PhoneChat, _ text: String, _ label: String) async throws -> PhoneChatUsage {
  var last = PhoneChatUsage()
  var words = ""
  for try await event in chat.send(text) {
    if case .text(let now) = event { words = now }
    if case .finished(let usage) = event { last = usage }
  }
  guard last.tokensOut > 0 else { throw BenchError.noAnswer }
  let writing = last.seconds - last.secondsToFirstWord
  say("\(label)|first word \(n(last.secondsToFirstWord)) s|\(n(Double(max(last.tokensOut - 1, 0)) / max(writing, 0.001))) tokens/s|\(words.split(whereSeparator: \.isWhitespace).count) words|in \(last.tokensIn) out \(last.tokensOut)|\(heat())")
  return last
}

private func plain(_ loaded: LoadedPhoneModel, _ model: BenchModel) throws -> PhoneChat {
  try PhoneChat(model: loaded, instructions: "You are the assistant on the person's phone. Answer in plain words.", prefill: model.prefill) { _ in .no }
}

/// A short question, then a long text, then a second question in the same chat.
public func speed(_ model: BenchModel, _ engine: LoadedPhoneModel.Engine) async throws {
  let file = try await fetch(model)
  let label = "\(model.name) \(engine == .graphics ? "graphics" : "processor")"
  say("\(label)|start|installed \(gb(PhoneMemory.installed)) GB|used \(gb(PhoneMemory.used)) GB|left \(gb(PhoneMemory.left)) GB|\(heat())")
  let watch = Watch()
  let loaded = LoadedPhoneModel(file: file, engine: engine)
  let chat = try plain(loaded, model)
  try await answer(chat, "Give me three ideas for a rainy Sunday at home, one sentence each.", "\(label)|first message, with loading")
  try await answer(chat, "Here are my mails:\n\n\(Array(repeating: mail, count: 12).joined(separator: "\n\n"))\n\nWhat does Marta want, in one sentence?", "\(label)|long text")
  try await answer(chat, "And by when?", "\(label)|next message")
  say("\(label)|memory|\(watch.stop())")
}

/// One mail read and put into one line, as a background check would do it.
public func oneMail(_ model: BenchModel) async throws {
  let file = try await fetch(model)
  let loaded = LoadedPhoneModel(file: file, engine: .processor, window: 2048)
  for round in 1...3 {
    let start = Date()
    try await answer(try plain(loaded, model), "Say in one short line, at most 15 words, what this mail says and by when:\n\n\(mail)", "\(model.name) processor|mail \(round)\(round == 1 ? ", with loading" : "")")
    say("\(model.name) processor|mail \(round) took \(n(Date().timeIntervalSince(start))) s in all")
  }
}

/// Writes without a break and says every half minute how fast it still is.
public func keepGoing(_ model: BenchModel, minutes: Double) async throws {
  let file = try await fetch(model)
  let watch = Watch()
  let loaded = LoadedPhoneModel(file: file)
  let end = Date().addingTimeInterval(minutes * 60)
  var round = 0
  while Date() < end {
    round += 1
    try await answer(try plain(loaded, model), "Write a story of about 300 words about a lighthouse keeper, number \(round).", "\(model.name) graphics|going, round \(round)")
  }
  say("\(model.name) graphics|still alive after \(minutes) min|\(watch.stop())")
}

private struct Fixture: Decodable {
  struct ToolRow: Decodable { let name, summary, schema: String }
  struct Ask: Decodable { let ask: String; let want: String?; let words: [[String]] }
  let system: String
  let tools: [ToolRow]
  let asks: [Ask]
}

private actor Calls {
  var seen: [(String, String)] = []
  func add(_ name: String, _ arguments: String) { seen.append((name, arguments)) }
}

/// The 20 asks, this time through the library the app will use. The person says no to every call; only the first call counts.
public func twentyAsks(_ model: BenchModel, _ engine: LoadedPhoneModel.Engine) async throws {
  let fixture = try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: Bundle.module.url(forResource: "asks", withExtension: "json")!))
  let loaded = LoadedPhoneModel(file: try await fetch(model), engine: engine)
  var right = 0
  for row in fixture.asks {
    let calls = Calls()
    let tools = fixture.tools.map { PhoneTool(name: $0.name, summary: $0.summary, schema: Data($0.schema.utf8), effect: .reads) { _ in "" } }
    let chat = try PhoneChat(model: loaded, instructions: fixture.system, tools: tools, prefill: model.prefill) { question in
      await calls.add(question.tool, question.argumentsJSON)
      return .no
    }
    var words = ""
    for try await event in chat.send(row.ask, temperature: 0) { if case .text(let now) = event { words = now } }
    let first = await calls.seen.first
    let text = (first?.1 ?? words).lowercased().replacingOccurrences(of: "\\/", with: "/")
    let ok = first?.0 == row.want && row.words.allSatisfy { $0.contains { text.contains($0) } }
    right += ok ? 1 : 0
    say("\(model.name)|\(ok ? "right" : "WRONG")|\(row.ask)|wanted \(row.want ?? "no tool")|\(first.map { "\($0.0) \($0.1)" } ?? String(words.prefix(90)))")
  }
  say("\(model.name)|asks through the library|\(right) of \(fixture.asks.count)")
}
