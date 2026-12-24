import Dependencies
import Foundation
import Sharing

/// A maker's own error code, in the words a person reads (`COMPUTER-SPEECH-API.md`, part 5).
nonisolated enum VoiceMakerProblem: Equatable, Sendable {
  case keyRefused, noKey, noCredit, busy, tooLong, unsupported, makerDown
  case other(String)

  init(code: String) {
    switch code {
    case "key_refused": self = .keyRefused
    case "no_key": self = .noKey
    case "no_credit": self = .noCredit
    case "busy": self = .busy
    case "too_long": self = .tooLong
    case "unsupported": self = .unsupported
    case "maker_down": self = .makerDown
    default: self = .other(code)
    }
  }

  /// The one way on, short enough for a row. A code this build doesn't know says nothing.
  var sentence: String? {
    switch self {
    case .keyRefused: "Check the key"
    case .noKey: "Add a key on your computer"
    case .noCredit: "Credit used up"
    case .busy: "Busy. Try again in a moment"
    case .tooLong: "Too long for it"
    case .unsupported: "Not possible with this model"
    case .makerDown: "Not answering"
    case .other: nil
    }
  }

  /// What the phone says in one sentence when a maker with this problem reads nothing.
  func fallback(maker: String) -> String {
    switch self {
    case .keyRefused: "\(maker) didn’t accept the key on your computer."
    case .noKey: "\(maker) has no key on your computer."
    case .noCredit: "\(maker) has no credit left."
    case .busy: "\(maker) is busy right now."
    case .tooLong: "\(maker) couldn’t read that much text."
    case .unsupported: "\(maker) can’t read with that voice."
    case .makerDown: "\(maker) isn’t answering."
    case .other: "\(maker) didn’t answer."
    }
  }
}

/// One maker the computer lists, live from its own answer.
nonisolated struct VoiceMaker: Equatable, Identifiable, Sendable {
  var id: String
  var name: String
  /// The computer holds a usable key for it.
  var ready: Bool
  /// Its own list for this key offers speech, and transcription.
  var speaks: Bool
  var hears: Bool
  /// A maker the person added by its address.
  var ownAddress: Bool = false
  /// Where a key for it is made. Only some makers give one.
  var keyUrl: String? = nil
  var problem: VoiceMakerProblem? = nil

  /// Only what the computer says is ready stands as ready.
  var isReady: Bool { ready && problem != .keyRefused }
}

/// A maker's price as its own list gives it: never guessed.
nonisolated struct VoicePrice: Equatable, Sendable {
  /// US dollars; nil when the maker gives none.
  var usd: Double? = nil
  /// `million characters`, `hour` or `million tokens`.
  var per: String? = nil
  var usdOut: Double? = nil
  /// ElevenLabs bills credits by plan.
  var credits: Double? = nil
  var creditPer: String? = nil

  /// What a row says: a price, or who to ask.
  func text(maker: String) -> String {
    if let credits, let creditPer {
      return "\(Self.count(credits)) credit\(credits == 1 ? "" : "s") a \(creditPer)"
    }
    guard let usd, let per else { return "Price: see \(maker)" }
    guard usd > 0 else { return "Free" }
    let unit = per == "hour" ? "an hour" : "a \(per)"
    if let usdOut { return "\(Self.money(usd)) in, \(Self.money(usdOut)) out \(unit)" }
    return "\(Self.money(usd)) \(unit)"
  }

  /// Every cent the maker names: "$80", "$2.50", "$0.0043".
  private static func money(_ usd: Double) -> String {
    usd.formatted(.currency(code: "USD").precision(.fractionLength(usd == usd.rounded() ? 0 ... 0 : 2 ... 6)))
  }

  private static func count(_ value: Double) -> String {
    value.formatted(.number.precision(.fractionLength(value < 10 ? 1 : 0)))
  }
}

/// One model a maker lists for speech.
nonisolated struct VoiceSpeechModel: Equatable, Identifiable, Sendable {
  var id: String
  var name: String
  var price: VoicePrice?
  /// How many voices it has; nil when the maker lists none.
  var voices: Int?
  var maxCharacters: Int?
  var instructions: Bool

  /// "21 voices"; nothing when the maker doesn't say.
  var voicesNote: String? {
    voices.map { $0 == 1 ? "1 voice" : "\($0) voices" }
  }
}

/// One model a maker lists for writing speech down.
nonisolated struct VoiceTranscriptModel: Equatable, Identifiable, Sendable {
  var id: String
  var name: String
  var price: VoicePrice?
}

/// Everything a maker lists, as it last answered.
nonisolated struct VoiceMakerModels: Equatable, Sendable {
  var speech: [VoiceSpeechModel] = []
  var transcription: [VoiceTranscriptModel] = []
  var readAt: Date?
}

/// One voice a maker offers, with a free recording when it gives one.
nonisolated struct VoiceMakerVoice: Equatable, Identifiable, Sendable {
  var id: String
  var name: String
  var about: String?
  var language: String?
  /// A free recording from the maker. Nil: a play button costs the person money.
  var sample: String?

  init(id: String, name: String, about: String? = nil, language: String? = nil, sample: String? = nil) {
    self.id = id
    self.name = name
    self.about = about
    self.language = language
    self.sample = sample
  }

  /// What the row says under the name.
  var detail: String? {
    [about, language].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ").ifEmpty(nil)
  }
}

private nonisolated extension String {
  func ifEmpty(_ other: String?) -> String? { isEmpty ? other : self }
}

/// What a computer last said of its makers.
nonisolated enum VoiceMakersAnswer: Equatable, Sendable {
  case listed([VoiceMaker])
  /// A computer older than 2.6.0: it has no voice makers at all.
  case noRoute
  case noAnswer

  var makers: [VoiceMaker] {
    if case let .listed(makers) = self { return makers }
    return []
  }

  /// The makers that can be picked for a part now, the ready ones only.
  func ready(_ part: VoiceMakerPart) -> [VoiceMaker] {
    makers.filter { $0.isReady && $0.offers(part) }
  }

  /// The makers that need a key before they can be picked, for Add Another.
  func needingAKey(_ part: VoiceMakerPart) -> [VoiceMaker] {
    makers.filter { !$0.isReady && $0.offers(part) }
  }

  /// Whether the computer knows this part at all: a 404 shows today's page.
  var showsMakers: Bool {
    if case .listed = self { return true }
    return false
  }
}

nonisolated enum VoiceMakerModelsAnswer: Equatable, Sendable {
  case listed(VoiceMakerModels)
  case noRoute
  case noAnswer

  var models: VoiceMakerModels {
    if case let .listed(models) = self { return models }
    return VoiceMakerModels()
  }
}

nonisolated enum VoiceMakerVoicesAnswer: Equatable, Sendable {
  case listed([VoiceMakerVoice])
  case noAnswer

  var voices: [VoiceMakerVoice] {
    if case let .listed(voices) = self { return voices }
    return []
  }
}

nonisolated extension VoiceMaker {
  func offers(_ part: VoiceMakerPart) -> Bool {
    switch part {
    case .hears: hears
    case .speaks: speaks
    }
  }
}

/// Which of the four parts a maker is picked for: the two that leave this phone.
nonisolated enum VoiceMakerPart: String, CaseIterable, Sendable {
  case hears, speaks
}

/// What the person picked for one part on one computer, kept across restarts.
nonisolated struct VoiceMakerPick: Codable, Equatable, Sendable {
  var maker: String
  var makerName: String
  var model: String
  var modelName: String
  var voice: String?
  var voiceName: String?

  init(
    maker: String, makerName: String, model: String, modelName: String,
    voice: String? = nil, voiceName: String? = nil
  ) {
    self.maker = maker
    self.makerName = makerName
    self.model = model
    self.modelName = modelName
    self.voice = voice
    self.voiceName = voiceName
  }

  /// The row's value: the voice, else the model.
  var title: String { voiceName ?? modelName }

  /// Under the title: who runs it.
  var detail: String { makerName }
}

/// Both picks for one computer.
nonisolated struct VoiceMakerPicks: Codable, Equatable, Sendable {
  var hears: VoiceMakerPick?
  var speaks: VoiceMakerPick?

  init(hears: VoiceMakerPick? = nil, speaks: VoiceMakerPick? = nil) {
    self.hears = hears
    self.speaks = speaks
  }

  subscript(part: VoiceMakerPart) -> VoiceMakerPick? {
    get {
      switch part {
      case .hears: hears
      case .speaks: speaks
      }
    }
    set {
      switch part {
      case .hears: hears = newValue
      case .speaks: speaks = newValue
      }
    }
  }

  var isEmpty: Bool { hears == nil && speaks == nil }
}

extension SharedKey where Self == AppStorageKey<[String: VoiceMakerPicks]>.Default {
  /// Settings › Voice: what hears and what speaks, each computer's own (by
  /// `persistenceID`), so a restart or a switch keeps them.
  nonisolated static var voiceMakersByServer: Self {
    Self[.appStorage("voice-makers-by-server"), default: [:]]
  }
}

/// The picks as the phone reads them: the computer in front, and its part.
nonisolated enum VoiceMakerChoices {
  /// The pick for `part` on `server`, if the person made one.
  static func pick(_ part: VoiceMakerPart, on server: OpenCodeServer?) -> VoiceMakerPick? {
    guard let server else { return nil }
    @Shared(.voiceMakersByServer) var picks: [String: VoiceMakerPicks]
    return picks[server.persistenceID]?[part]
  }

  /// The pick for `part` on the computer in front.
  static func pick(_ part: VoiceMakerPart) -> (OpenCodeServer, VoiceMakerPick)? {
    @Shared(.savedServer) var savedServer
    guard let server = savedServer, let pick = pick(part, on: server) else { return nil }
    return (server, pick)
  }
}

/// What went wrong before any sound: the maker's code, or a stream that stopped early.
nonisolated enum VoiceSpeechError: Error, Equatable, LocalizedError, Sendable {
  case code(VoiceMakerProblem)
  case broken
  /// The computer doesn't know these calls: older than 2.6.0.
  case needsUpdate

  var errorDescription: String? {
    switch self {
    case let .code(problem): problem.sentence
    case .broken: "Couldn’t finish the sound"
    case .needsUpdate: "Update OpenRho on your computer"
    }
  }
}

/// The speech call's answer: how the sound comes, and the sound.
nonisolated struct VoiceSpeechClip: Equatable, Sendable {
  var audio: Data
  /// The format the maker really used, from `speech.start`.
  var format: String
  /// From `speech.start`: one maker sends 44,100.
  var sampleRate: Int
  var channels: Int

  /// Sound a player can take: PCM comes wrapped in a WAV header of its own rate.
  var playable: Data {
    format == "pcm" ? VoiceWAV.wrap(pcm: audio, sampleRate: sampleRate, channels: channels) : audio
  }
}

/// A WAV container for 16-bit little-endian PCM.
nonisolated enum VoiceWAV {
  static func wrap(pcm: Data, sampleRate: Int, channels: Int) -> Data {
    let rate = UInt32(max(1, sampleRate))
    let channelCount = UInt16(max(1, channels))
    var header = Data("RIFF".utf8)
    func write<T: FixedWidthInteger>(_ value: T) {
      withUnsafeBytes(of: value.littleEndian) { header.append(contentsOf: $0) }
    }
    write(UInt32(pcm.count) + 36)
    header.append(contentsOf: "WAVEfmt ".utf8)
    write(UInt32(16))
    write(UInt16(1))
    write(channelCount)
    write(rate)
    write(rate * UInt32(channelCount) * 2)
    write(UInt16(channelCount * 2))
    write(UInt16(16))
    header.append(contentsOf: "data".utf8)
    write(UInt32(pcm.count))
    return header + pcm
  }
}

/// What one speech call asks for.
nonisolated struct VoiceSpeechRequest: Equatable, Sendable {
  var maker: String
  var model: String
  var voice: String? = nil
  var text: String
  var format = "mp3"
  var speed: Double? = nil
  var instructions: String? = nil
}

/// One recording on its way to be written down.
nonisolated struct VoiceTranscriptRequest: Equatable, Sendable {
  var maker: String
  var model: String
  var language: String? = nil
  /// `audio/wav`, `audio/mp4` or `audio/mpeg`.
  var contentType: String
}

/// The computer's own calls, read: `COMPUTER-SPEECH-API.md`.
nonisolated enum VoiceMakerWire {
  static let makersPath = "/api/experimental/voice/makers"
  static let speechPath = "/api/experimental/voice/speech"
  static let transcriptionPath = "/api/experimental/voice/transcription"
  static let sampleText = "Hi, I’m ready to read your answers."
  /// A play button that costs money says so.
  static let sampleCharacters = sampleText.count

  // `endpoint(path:query:)` escapes a maker's or a model's id itself.
  static func modelsPath(_ maker: String) -> String {
    "\(makersPath)/\(maker)/models"
  }

  static func voicesPath(_ maker: String) -> String {
    "\(makersPath)/\(maker)/voices"
  }

  /// The makers in `data.makers`, tolerant of fields and makers this build
  /// doesn't know; a maker with no id can't be picked, so it's left out.
  static func makers(_ data: Data) -> [VoiceMaker]? {
    guard let root = try? JSONDecoder().decode(RealtimeJSON.self, from: data),
          case let .array(entries)? = root["data"]?["makers"]
    else { return nil }
    return entries.compactMap(maker)
  }

  /// What a makers answer means: a 404 is a computer older than 2.6.0, and
  /// anything else that isn't its list says nothing about makers.
  static func makersAnswer(statusCode: Int, data: Data) -> VoiceMakersAnswer {
    if hasNoRoute(statusCode, data) { return .noRoute }
    guard (200..<300).contains(statusCode), let makers = makers(data) else { return .noAnswer }
    return .listed(makers)
  }

  private static func maker(_ json: RealtimeJSON) -> VoiceMaker? {
    guard let id = json["id"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
          !id.isEmpty
    else { return nil }
    let problem = json["problem"]?.stringValue.map(VoiceMakerProblem.init(code:))
    return VoiceMaker(
      id: id,
      name: json["name"]?.stringValue ?? id,
      ready: json["ready"]?.boolValue ?? false,
      speaks: json["speaks"]?.boolValue ?? false,
      hears: json["hears"]?.boolValue ?? false,
      ownAddress: json["ownAddress"]?.boolValue ?? false,
      keyUrl: json["keyUrl"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 },
      problem: problem
    )
  }

  static func models(_ data: Data) -> VoiceMakerModels? {
    guard let root = try? JSONDecoder().decode(RealtimeJSON.self, from: data),
          let payload = root["data"]
    else { return nil }
    let readAt = payload["readAt"]?.numberValue.map { Date(timeIntervalSince1970: $0 / 1000) }
    let speech = (payload["speech"]?.arrayValue ?? []).compactMap { entry -> VoiceSpeechModel? in
      guard let id = entry["id"]?.stringValue else { return nil }
      return VoiceSpeechModel(
        id: id,
        name: entry["name"]?.stringValue ?? id,
        price: price(entry["price"]),
        voices: entry["voices"]?.numberValue.map { Int($0) },
        maxCharacters: entry["maxCharacters"]?.numberValue.map { Int($0) },
        instructions: entry["instructions"]?.boolValue ?? false
      )
    }
    let transcription = (payload["transcription"]?.arrayValue ?? []).compactMap { entry -> VoiceTranscriptModel? in
      guard let id = entry["id"]?.stringValue else { return nil }
      return VoiceTranscriptModel(
        id: id, name: entry["name"]?.stringValue ?? id, price: price(entry["price"])
      )
    }
    return VoiceMakerModels(speech: speech, transcription: transcription, readAt: readAt)
  }

  private static func price(_ json: RealtimeJSON?) -> VoicePrice? {
    guard let json, case .object = json else { return nil }
    return VoicePrice(
      usd: json["usd"]?.numberValue,
      per: json["per"]?.stringValue,
      usdOut: json["usdOut"]?.numberValue,
      credits: json["credits"]?.numberValue,
      creditPer: json["per"]?.stringValue
    )
  }

  static func voices(_ data: Data) -> [VoiceMakerVoice]? {
    guard let root = try? JSONDecoder().decode(RealtimeJSON.self, from: data),
          let entries = root["data"]?["voices"]?.arrayValue
    else { return nil }
    return entries.compactMap { entry -> VoiceMakerVoice? in
      guard let id = entry["id"]?.stringValue else { return nil }
      return VoiceMakerVoice(
        id: id,
        name: entry["name"]?.stringValue ?? id,
        about: entry["about"]?.stringValue,
        language: entry["language"]?.stringValue,
        sample: entry["sample"]?.stringValue.flatMap { $0.isEmpty ? nil : $0 }
      )
    }
  }

  /// The stream's `data:` lines. Whole only when `speech.audio.done` came.
  static func clip(_ data: Data) -> Result<VoiceSpeechClip, VoiceSpeechError> {
    guard let text = String(data: data, encoding: .utf8) else { return .failure(.broken) }
    var format = "mp3"
    var sampleRate = 24_000
    var channels = 1
    var audio = Data()
    var done = false
    for line in text.split(whereSeparator: \.isNewline) {
      guard line.hasPrefix("data:") else { continue }
      let payload = String(line.dropFirst("data:".count)).trimmingCharacters(in: .whitespaces)
      guard let json = try? JSONDecoder().decode(RealtimeJSON.self, from: Data(payload.utf8)) else { continue }
      switch json["type"]?.stringValue {
      case "speech.start":
        format = json["format"]?.stringValue ?? format
        sampleRate = json["sampleRate"]?.numberValue.map { Int($0) } ?? sampleRate
        channels = json["channels"]?.numberValue.map { Int($0) } ?? channels
      case "speech.audio.delta":
        if let chunk = json["audio"]?.stringValue.flatMap({ Data(base64Encoded: $0) }) {
          audio.append(chunk)
        }
      case "speech.audio.done":
        done = true
      case "error":
        return .failure(.code(VoiceMakerProblem(code: json["code"]?.stringValue ?? "")))
      default:
        continue
      }
    }
    guard done, !audio.isEmpty else { return .failure(.broken) }
    return .success(VoiceSpeechClip(audio: audio, format: format, sampleRate: sampleRate, channels: channels))
  }

  /// An older computer answers 404; from away it refuses what it doesn't know.
  static func hasNoRoute(_ statusCode: Int, _ data: Data) -> Bool {
    statusCode == 404 || OpenCodeClientError.refusal(in: data) == "machine_scope"
  }

  /// A failure answer's code, before any sound.
  static func error(statusCode: Int, data: Data) -> VoiceSpeechError {
    if hasNoRoute(statusCode, data) { return .needsUpdate }
    if let root = try? JSONDecoder().decode(RealtimeJSON.self, from: data),
       let code = root["code"]?.stringValue {
      return .code(VoiceMakerProblem(code: code))
    }
    if let root = try? JSONDecoder().decode(RealtimeJSON.self, from: data),
       let code = root["data"]?["code"]?.stringValue {
      return .code(VoiceMakerProblem(code: code))
    }
    return .code(VoiceMakerProblem(code: ""))
  }

  /// The text a recording was written down as. Nothing heard is an empty text.
  static func transcript(_ data: Data) -> String? {
    guard let root = try? JSONDecoder().decode(RealtimeJSON.self, from: data) else { return nil }
    return root["data"]?["text"]?.stringValue
  }
}

private nonisolated extension RealtimeJSON {
  var boolValue: Bool? {
    if case let .bool(value) = self { return value }
    return nil
  }

  var numberValue: Double? {
    if case let .number(value) = self { return value }
    return nil
  }

  var arrayValue: [RealtimeJSON]? {
    if case let .array(value) = self { return value }
    return nil
  }
}

/// One short sentence for a maker that did nothing, and who did it instead.
nonisolated enum VoiceMakerSay {
  static func why(_ error: any Error, maker: String) -> String {
    switch error as? VoiceSpeechError {
    case let .code(problem)?: problem.fallback(maker: maker)
    case .needsUpdate?: "Your computer needs a newer OpenRho."
    case .broken?, nil: "\(maker) didn’t answer."
    }
  }

  @MainActor static func reading(_ error: any Error, maker: String) -> String {
    "\(why(error, maker: maker)) Your \(ThisDevice.name) reads this one."
  }

  @MainActor static func dictation(_ error: any Error, maker: String) -> String {
    "\(why(error, maker: maker)) Your \(ThisDevice.name) wrote this down."
  }
}

/// The key a sample plays under: one per maker, model and voice.
nonisolated enum VoiceMakerSample {
  static func key(maker: String, model: String, voice: String) -> String {
    "\(maker)|\(model)|\(voice)"
  }
}

/// The computer's speech calls, made on the person's own keys there. A key
/// never travels to this phone.
nonisolated struct ComputerSpeechClient: Sendable {
  var makers: @Sendable (_ server: OpenCodeServer) async -> VoiceMakersAnswer
  var models: @Sendable (_ server: OpenCodeServer, _ maker: String) async -> VoiceMakerModelsAnswer
  var voices: @Sendable (_ server: OpenCodeServer, _ maker: String, _ model: String?) async -> VoiceMakerVoicesAnswer
  var speak: @Sendable (_ server: OpenCodeServer, _ request: VoiceSpeechRequest) async throws -> VoiceSpeechClip
  /// The recording's words; empty when nothing was heard.
  var transcribe: @Sendable (_ server: OpenCodeServer, _ request: VoiceTranscriptRequest, _ recording: Data) async throws -> String
  /// A maker's own free recording of a voice.
  var sample: @Sendable (_ address: String) async throws -> VoiceSpeechClip = { _ in throw VoiceSpeechError.broken }
  /// One short clip, through the app's own player: a second tap stops it.
  var play: @Sendable (_ clip: VoiceSpeechClip) async throws -> Void
  var stop: @Sendable () async -> Void
}

nonisolated extension ComputerSpeechClient: DependencyKey {
  static let liveValue: Self = {
    @Sendable func makeRequest(
      _ server: OpenCodeServer, path: String, method: String = "GET", query: [URLQueryItem] = [],
      contentType: String? = nil, accept: String = "application/json", body: Data? = nil, timeout: TimeInterval = 20
    ) -> URLRequest? {
      @Dependency(\.serverLink) var link
      guard let url = link.resolve(server).endpoint(path: path, query: query) else { return nil }
      var request = URLRequest(url: url)
      request.httpMethod = method
      request.timeoutInterval = timeout
      request.setValue(accept, forHTTPHeaderField: "Accept")
      if let body {
        request.setValue(contentType ?? "application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
      }
      server.authorize(&request)
      return request
    }

    @Sendable func get(_ server: OpenCodeServer, path: String, query: [URLQueryItem] = []) async -> (Int, Data)? {
      guard let request = makeRequest(server, path: path, query: query) else { return nil }
      @Dependency(\.openCodeTransport) var transport
      guard let (data, response) = try? await transport.request.data(for: request),
            let http = response as? HTTPURLResponse
      else { return nil }
      return (http.statusCode, data)
    }

    @Sendable func send(_ server: OpenCodeServer, _ speech: VoiceSpeechRequest) async throws -> VoiceSpeechClip {
      var fields: [String: RealtimeJSON] = [
        "maker": .string(speech.maker), "model": .string(speech.model), "text": .string(speech.text),
        "format": .string(speech.format),
      ]
      if let voice = speech.voice, !voice.isEmpty { fields["voice"] = .string(voice) }
      if let speed = speech.speed { fields["speed"] = .number(speed) }
      if let instructions = speech.instructions, !instructions.isEmpty { fields["instructions"] = .string(instructions) }
      let body = try JSONEncoder().encode(RealtimeJSON.object(fields))
      guard let urlRequest = makeRequest(
        server, path: VoiceMakerWire.speechPath, method: "POST", accept: "text/event-stream", body: body, timeout: 60
      ) else { throw VoiceSpeechError.needsUpdate }
      @Dependency(\.openCodeTransport) var transport
      let data: Data
      let response: URLResponse
      do {
        (data, response) = try await transport.request.data(for: urlRequest)
      } catch is CancellationError {
        throw CancellationError()
      } catch {
        guard !Task.isCancelled else { throw CancellationError() }
        AppLog.voice.error("Voice maker speech failed: \(OpenCodeClient.logDescription(error))")
        throw VoiceSpeechError.broken
      }
      guard let http = response as? HTTPURLResponse else { throw VoiceSpeechError.broken }
      guard (200..<300).contains(http.statusCode) else {
        AppLog.voice.notice("Voice maker speech HTTP \(http.statusCode)")
        throw VoiceMakerWire.error(statusCode: http.statusCode, data: data)
      }
      switch VoiceMakerWire.clip(data) {
      case let .success(clip): return clip
      case let .failure(error): throw error
      }
    }

    return Self(
      makers: { server in
        guard let (status, data) = await get(server, path: VoiceMakerWire.makersPath) else { return .noAnswer }
        return VoiceMakerWire.makersAnswer(statusCode: status, data: data)
      },
      models: { server, maker in
        guard let (status, data) = await get(server, path: VoiceMakerWire.modelsPath(maker)) else { return .noAnswer }
        if VoiceMakerWire.hasNoRoute(status, data) { return .noRoute }
        guard (200..<300).contains(status), let models = VoiceMakerWire.models(data) else { return .noAnswer }
        return .listed(models)
      },
      voices: { server, maker, model in
        let query = (model?.isEmpty == false) ? [URLQueryItem(name: "model", value: model)] : []
        guard let (status, data) = await get(server, path: VoiceMakerWire.voicesPath(maker), query: query),
              (200..<300).contains(status), let voices = VoiceMakerWire.voices(data)
        else { return .noAnswer }
        return .listed(voices)
      },
      speak: { server, speech in try await send(server, speech) },
      transcribe: { server, transcript, recording in
        var query = [
          URLQueryItem(name: "maker", value: transcript.maker),
          URLQueryItem(name: "model", value: transcript.model),
        ]
        if let language = transcript.language, !language.isEmpty {
          query.append(URLQueryItem(name: "language", value: language))
        }
        guard let urlRequest = makeRequest(
          server, path: VoiceMakerWire.transcriptionPath, method: "POST", query: query,
          contentType: transcript.contentType, body: recording, timeout: 30
        ) else { throw VoiceSpeechError.needsUpdate }
        @Dependency(\.openCodeTransport) var transport
        let data: Data
        let response: URLResponse
        do {
          (data, response) = try await transport.request.data(for: urlRequest)
        } catch is CancellationError {
          throw CancellationError()
        } catch {
          guard !Task.isCancelled else { throw CancellationError() }
          throw VoiceSpeechError.broken
        }
        guard let http = response as? HTTPURLResponse else { throw VoiceSpeechError.broken }
        guard (200..<300).contains(http.statusCode) else {
          throw VoiceMakerWire.error(statusCode: http.statusCode, data: data)
        }
        guard let text = VoiceMakerWire.transcript(data) else { throw VoiceSpeechError.broken }
        return text
      },
      sample: { address in
        guard let url = URL(string: address), url.scheme == "https",
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty
        else { throw VoiceSpeechError.broken }
        return VoiceSpeechClip(audio: data, format: "", sampleRate: 0, channels: 1)
      },
      play: { clip in
        @Dependency(\.voicePreview) var preview
        try await preview.playClip(clip.playable)
      },
      stop: {
        @Dependency(\.voicePreview) var preview
        await preview.stopClip()
      }
    )
  }()

  static let testValue = Self(
    makers: { _ in .noAnswer },
    models: { _, _ in .noAnswer },
    voices: { _, _, _ in .noAnswer },
    speak: { _, _ in throw VoiceSpeechError.broken },
    transcribe: { _, _, _ in "" },
    play: { _ in },
    stop: {}
  )
}

nonisolated extension DependencyValues {
  var computerSpeech: ComputerSpeechClient {
    get { self[ComputerSpeechClient.self] }
    set { self[ComputerSpeechClient.self] = newValue }
  }
}
