// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import ComposableArchitecture
import Foundation
import Testing
import UIKit
@testable import OpenCode

nonisolated private func temporaryDirectory() -> URL {
  FileManager.default.temporaryDirectory.appending(component: "reports-test-\(UUID().uuidString)", directoryHint: .isDirectory)
}

nonisolated private func event(_ name: String, at seconds: TimeInterval = 0, wall: Date = Date(timeIntervalSince1970: 1_000), kind: DiagnosticsEvent.Kind = .mark) -> DiagnosticsEvent {
  DiagnosticsEvent(id: UUID(), kind: kind, monotonicSeconds: seconds, wallDate: wall, name: name)
}

struct DiagnosticsJournalTests {
  @Test func rotatesWithinTwoSegmentsAndHandsTheTailToTheNextRun() throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let journal = DiagnosticsJournal(directory: directory, segmentBytes: 4_000)
    #expect(journal.open(recording: true).endedUnexpectedly == false)
    for index in 0..<400 { journal.append(event("event_\(index)", at: Double(index))) }
    journal.flush()

    let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])
    let total = try files.reduce(0) { $0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
    #expect(total <= 2 * 4_000)
    let written = journal.currentRunEvents()
    #expect(written.last?.name == "event_399")
    #expect(written.count < 400)

    // The next launch reads this run as its previous one, newest last.
    let next = DiagnosticsJournal(directory: directory, segmentBytes: 4_000)
    _ = next.open(recording: true)
    #expect(next.previousRunEvents().map(\.name) == written.map(\.name))
    #expect(next.currentRunEvents().isEmpty)
  }

  @Test func aRunThatEndsInTheForegroundIsUnexpected() {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let first = DiagnosticsJournal(directory: directory)
    _ = first.open(recording: true)
    first.append(event("launched"))
    first.markForeground()
    first.flush()
    #expect(DiagnosticsJournal(directory: directory).open(recording: true).endedUnexpectedly)

    let second = DiagnosticsJournal(directory: directory)
    _ = second.open(recording: true)
    second.append(event("launched"))
    second.markForeground()
    second.markBackground(waits: true)  // waited for, as at termination
    #expect(DiagnosticsJournal(directory: directory).open(recording: true).endedUnexpectedly == false)
  }

  @Test func recorderPersistsEventsAndForgetsThemWhenTurnedOff() {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let journal = DiagnosticsJournal(directory: directory)
    let recorder = DiagnosticsRecorder(defaults: nil, defaultEnabled: true, journal: journal)
    #expect(recorder.isEnabled)
    recorder.recordMark("app_launch", sessionID: nil)
    journal.flush()
    #expect(journal.currentRunEvents().map(\.name) == ["app_launch"])

    recorder.setEnabled(false)
    journal.flush()
    #expect(journal.currentRunEvents().isEmpty)
    #expect(journal.previousRunEvents().isEmpty)
  }
}

struct InternalBuildTests {
  @Test func debugAndTestFlightRecordButTheAppStoreDoesNot() {
    #expect(InternalBuild.detect(isDebug: true, receiptURL: nil))
    #expect(InternalBuild.detect(isDebug: false, receiptURL: URL(fileURLWithPath: "/app/StoreKit/sandboxReceipt")))
    #expect(!InternalBuild.detect(isDebug: false, receiptURL: URL(fileURLWithPath: "/app/StoreKit/receipt")))
    #expect(!InternalBuild.detect(isDebug: false, receiptURL: nil))
  }

  @Test func recordingDefaultsOnOnlyWhereAsked() throws {
    #expect(DiagnosticsRecorder(defaults: nil, defaultEnabled: true).isEnabled)
    #expect(!DiagnosticsRecorder(defaults: nil).isEnabled)
    let suite = "diagnostics-test-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(false, forKey: DiagnosticsRecorder.defaultsKey)
    // Turning the toggle off sticks, even in builds that default on.
    #expect(!DiagnosticsRecorder(defaults: defaults, defaultEnabled: true).isEnabled)
  }

  @Test func voiceExcerptsFollowIncludeTranscripts() throws {
    let suite = "diagnostics-test-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let recorder = DiagnosticsRecorder(enabled: true, defaults: defaults, defaultEnabled: true)
    recorder.recordVoice("voice_user_transcript", sessionID: "ses_1", detail: "item=a", excerpt: String(repeating: "word ", count: 60))
    let first = try #require(recorder.snapshot().first)
    #expect(first.kind == .voice)
    #expect(first.excerpt?.count == DiagnosticsRecorder.excerptLimit)
    #expect(first.excerpt?.hasSuffix("…") == true)
    #expect(recorder.exportText().contains("voice_user_transcript item=a “word word"))
    recorder.setIncludesTranscripts(false)
    recorder.recordVoice("voice_user_transcript", sessionID: "ses_1", detail: "item=b", excerpt: "secret")
    let events = recorder.snapshot()
    #expect(events.map(\.kind) == [.voice, .voice])
    #expect(events.allSatisfy { $0.excerpt == nil })
    #expect(!recorder.exportText().contains("secret"))
  }
}

struct ProblemReportBundleTests {
  let device = ProblemReportDevice(appVersion: "0.1.0", build: "37", distribution: "TestFlight", system: "iOS 26.0", model: "iPhone18,2")

  @Test func bundleCarriesContextTimelineAppLogAndScreenshotWithoutSecrets() throws {
    let context = ProblemReportContext(
      sessionID: "ses_abc", serverID: "srv_persistence_1",
      screen: "Session", project: "opencode-ios",
      connection: "Connected", call: "Reconnecting… · 1 request working"
    )
    let events = [
      event("request_end", at: 1, kind: .requestEnd),
      event("voice_connected", at: 2, kind: .voice),
      event("voice_dropped", at: 3, kind: .voice),
    ]
    let bundle = ProblemReportBuilder.make(
      id: UUID(), note: "Stuck after reconnect",
      context: context, device: device, now: Date(timeIntervalSince1970: 2_000), events: events,
      appLog: ["2026-10-18T12:00:00Z notice network: GET /api/info: HTTP 200 after 42 ms"],
      screenshot: Data(repeating: 1, count: 1_000)
    )
    #expect(Set(bundle.files.keys) == ["timeline.txt", "timeline.json", "app-log.txt", "screenshot.jpg"])
    #expect(bundle.report.highlights.count == 2, "Successful requests aren't highlights")
    let summary = ProblemReportBuilder.summary(bundle.report, hasScreenshot: true)
    for expected in [
      "Problem report", "> Stuck after reconnect",
      "0.1.0 (37), TestFlight", "iPhone18,2, iOS 26.0",
      "- Session: `ses_abc`", "- Server ID: `srv_persistence_1`",
      "`ses_abc` in opencode-ios", "Reconnecting… · 1 request working", "voice_dropped"
    ] {
      #expect(summary.contains(expected), "\(expected)")
    }
    let everything = summary + bundle.files.values.map { String(decoding: $0, as: UTF8.self) }.joined()
    #expect(everything.contains("GET /api/info: HTTP 200 after 42 ms"))
    #expect(!summary.contains("Live Activities"))
  }

  @Test func summaryNamesTheLiveActivityState() {
    var device = device
    device.liveActivities = "Off in Settings · Couldn’t start: ActivityAuthorizationError.denied"
    let bundle = ProblemReportBuilder.make(
      id: UUID(), context: ProblemReportContext(),
      device: device, now: Date(timeIntervalSince1970: 2_000), events: [], screenshot: nil
    )
    let summary = ProblemReportBuilder.summary(bundle.report, hasScreenshot: false)
    #expect(summary.contains("- Live Activities: Off in Settings · Couldn’t start: ActivityAuthorizationError.denied"))
  }

  @Test func staysWithinTheSizeBudget() {
    let reason = String(repeating: "x", count: 400)
    var events: [DiagnosticsEvent] = []
    for index in 0..<8_000 {
      var value = event("voice_assistant_done", at: Double(index), kind: .voice)
      value.reason = reason
      events.append(value)
    }
    let bundle = ProblemReportBuilder.make(
      id: UUID(), crashedLastRun: true, context: .init(), device: device,
      now: Date(timeIntervalSince1970: 2_000), events: events, previousRun: events,
      screenshot: Data(repeating: 0, count: ProblemReportBuilder.screenshotLimit + 1)
    )
    let total = bundle.files.values.reduce(0) { $0 + $1.count }
    #expect(total < 2_000_000)
    #expect(bundle.files["screenshot.jpg"] == nil, "An oversized screenshot is left out")
    #expect(bundle.files["previous-run.txt"] != nil)
    // The newest events survive the cut.
    let json = String(decoding: bundle.files["timeline.json"]!, as: UTF8.self)
    #expect(json.contains("\"monotonicSeconds\" : 7999"))
  }

  @Test func previousRunIsAttachedOnlyAfterACrashOrWhenRecent() {
    let old = [event("old", wall: Date(timeIntervalSince1970: 0))]
    let now = Date(timeIntervalSince1970: 10_000)
    let report = ProblemReportBuilder.make(id: UUID(), context: .init(), device: device, now: now, events: [], previousRun: old, screenshot: nil)
    #expect(report.files["previous-run.txt"] == nil)
    let crash = ProblemReportBuilder.make(id: UUID(), crashedLastRun: true, context: .init(), device: device, now: now, events: [], previousRun: old, screenshot: nil)
    #expect(crash.files["previous-run.txt"] != nil)
    #expect(crash.report.highlights.isEmpty, "Plain marks aren't highlights")
  }
}

@MainActor
struct VoiceTimelineTests {
  let server = OpenCodeServer(url: "http://localhost:4096", username: "", password: "")
  let session = OpenCodeSession(id: "ses_voice", title: "Voice lab", projectID: "p", directory: "/Users/kit/project", updatedAt: .distantPast)

  @Test func marksEachTurnOfACall() async {
    let marks = LockIsolated<[String]>([])
    var state = VoiceFeature.State(server: server, session: session)
    state.phase = .live
    let store = TestStore(initialState: state) { VoiceFeature() } withDependencies: {
      $0.date.now = Date(timeIntervalSince1970: 0)
      $0.continuousClock = ImmediateClock()
      $0.voiceCall.completeFunction = { _, _ in }
      $0.voiceWork.submit = { _, _ in VoiceWorkAdmission(promptID: "msg_1") }
      $0.voiceWork.awaitReply = { _, _, _ in "Done." }
      $0.diagnostics.voice = { name, sessionID, detail, excerpt in
        marks.withValue { $0.append([name, sessionID ?? "-", detail ?? "", excerpt ?? ""].joined(separator: "|")) }
      }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.callEvent(.userSpeechStarted))
    await store.send(.callEvent(.userTranscript(itemID: "u1", text: "fix the upload test", final: true)))
    await store.send(.callEvent(.functionCall(callID: "c1", name: "delegate", arguments: .object(["text": .string("Fix the upload test")]))))
    await store.receive(\.workAdmitted)
    await store.receive(\.workReplied)
    await store.send(.callEvent(.assistantDelta(itemID: "a1", delta: "Done")))
    await store.send(.callEvent(.assistantDelta(itemID: "a1", delta: ".")))
    await store.send(.callEvent(.userSpeechStarted))
    await store.send(.callEvent(.reconnecting))
    await store.send(.callEvent(.reconnected))
    await store.send(.callDropped)

    #expect(marks.value == [
      "voice_user_speech_started|ses_voice||",
      "voice_user_transcript|ses_voice|item=u1|fix the upload test",
      "voice_delegate_requested|ses_voice|callID=c1|Fix the upload test",
      "voice_work_admitted|ses_voice|callID=c1 promptID=msg_1|",
      "voice_reply_received|ses_voice|callID=c1|Done.",
      "voice_assistant_started|ses_voice|item=a1|",
      "voice_barge_in|ses_voice||",
      "voice_user_speech_started|ses_voice||",
      "voice_reconnecting|ses_voice||",
      "voice_reconnected|ses_voice||",
      "voice_dropped|ses_voice||",
    ])
  }
}

// MARK: Review fixes

struct DiagnosticsPrivacyTests {
  @Test func turningTranscriptsOffForgetsEveryExcerpt() throws {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let suite = "diagnostics-test-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    // A previous run that kept an excerpt.
    let earlier = DiagnosticsJournal(directory: directory, build: "1 (1)")
    _ = earlier.open(recording: true)
    var spoken = event("voice_user_transcript", kind: .voice)
    spoken.excerpt = "my bank password is hunter2"
    earlier.append(spoken)
    earlier.flush()

    let journal = DiagnosticsJournal(directory: directory, build: "1 (1)")
    let recorder = DiagnosticsRecorder(defaults: defaults, defaultEnabled: true, journal: journal)
    recorder.recordVoice("voice_user_transcript", sessionID: nil, excerpt: "call my mother")
    journal.flush()
    #expect(recorder.snapshot().first?.excerpt == "call my mother")
    #expect(recorder.previousRunEvents().first?.excerpt == "my bank password is hunter2")

    recorder.setIncludesTranscripts(false)
    journal.flush()
    #expect(recorder.snapshot().allSatisfy { $0.excerpt == nil })
    #expect(recorder.previousRunEvents().allSatisfy { $0.excerpt == nil })
    #expect(journal.currentRunEvents().allSatisfy { $0.excerpt == nil })
    #expect(journal.previousRunEvents().allSatisfy { $0.excerpt == nil })
    let onDisk = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
      .map { String(decoding: (try? Data(contentsOf: $0)) ?? Data(), as: UTF8.self) }.joined()
    #expect(!onDisk.contains("hunter2"))
    #expect(!onDisk.contains("mother"))
    #expect(onDisk.contains("voice_user_transcript"), "The marks stay; only what was said goes")
  }

  @Test func pairingCodesAndFilePathsNeverReachTheTimeline() throws {
    #expect(DiagnosticsRecorder.redactedPath("/auth/connect/abc123-secret") == "/auth/connect/<redacted>")
    #expect(DiagnosticsRecorder.redactedPath("/api/fs/read/Users/kit/notes.md") == "/api/fs/read/<redacted>")
    #expect(DiagnosticsRecorder.redactedPath("/api/session/ses_1/message") == "/api/session/ses_1/message")
    let recorder = DiagnosticsRecorder(enabled: true, defaults: nil)
    let url = try #require(URL(string: "https://box.example/auth/connect/abc123-secret"))
    recorder.requestStarted(id: "pair", method: "GET", url: url, reason: "/auth/connect/abc123-secret")
    recorder.requestEnded(id: "pair", method: "GET", url: url, statusCode: 401, errorCategory: .unauthorized, decodedBytes: 0, contentEncoding: nil)
    let export = String(decoding: recorder.exportJSON(), as: UTF8.self) + recorder.exportText()
    #expect(!export.contains("abc123-secret"))
    #expect(export.contains("/auth/connect/<redacted>"))
  }

  @Test func screenshotsOnlyInTheForegroundAndAwayFromCredentials() {
    #expect(WindowSnapshot.isAllowed(applicationState: .active, credentialSurfaces: 0, firstResponder: nil))
    #expect(!WindowSnapshot.isAllowed(applicationState: .background, credentialSurfaces: 0, firstResponder: nil))
    #expect(!WindowSnapshot.isAllowed(applicationState: .inactive, credentialSurfaces: 0, firstResponder: nil))
    #expect(!WindowSnapshot.isAllowed(applicationState: .active, credentialSurfaces: 1, firstResponder: nil))
    let secure = UITextField()
    secure.isSecureTextEntry = true
    #expect(!WindowSnapshot.isAllowed(applicationState: .active, credentialSurfaces: 0, firstResponder: secure))
    #expect(WindowSnapshot.isAllowed(applicationState: .active, credentialSurfaces: 0, firstResponder: UITextField()))
  }

  @Test func changeNotificationsAreCoalesced() async throws {
    let recorder = DiagnosticsRecorder(enabled: true, defaults: nil)
    let posts = LockIsolated(0)
    let observer = NotificationCenter.default.addObserver(forName: DiagnosticsRecorder.didChange, object: recorder, queue: nil) { _ in
      posts.withValue { $0 += 1 }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    for index in 0..<300 { recorder.recordMark("mark_\(index)", sessionID: nil) }
    #expect(await eventually { posts.value > 0 })
    #expect((1...2).contains(posts.value), "\(posts.value) notifications for 300 events")
  }

  @Test func diagnosticsIndexesMetricsByRequest() {
    var metrics = event("network_metrics", kind: .networkMetrics)
    metrics.requestID = "r1"
    var end = event("request_end", kind: .requestEnd)
    end.requestID = "r1"
    #expect(DiagnosticsTroubleshootingView.metricsByRequest([end, metrics])["r1"]?.name == "network_metrics")
  }
}

struct CrashReportTests {
  let device = ProblemReportDevice(appVersion: "0.1.0", build: "37", distribution: "TestFlight", system: "iOS 26.0", model: "iPhone18,2")

  @Test func anUpdateIsNotACrash() {
    let directory = temporaryDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let old = DiagnosticsJournal(directory: directory, build: "0.1.0 (36)")
    _ = old.open(recording: true)
    old.append(event("launched"))
    old.markForeground()
    old.flush()
    // The update replaced the process while it was in the foreground.
    let updated = DiagnosticsJournal(directory: directory, build: "0.1.0 (37)").open(recording: true)
    #expect(updated.endedUnexpectedly == false)
  }
}

@MainActor
struct TraceUploadsTests {
  private let context = ProblemReportContext(
    sessionID: "ses_1", serverID: "srv_1",
    screen: "Session", project: "opencode-ios", connection: "Connected"
  )

  private let server = OpenCodeServer(url: "https://box.ts.net:4096", username: "opencode", password: "pw")
  private let id = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

  @Test func nothingOpensWithDeveloperModeOff() async {
    let store = TestStore(initialState: TraceUploadsFeature.State()) {
      TraceUploadsFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.problemReportAccess.isEnabled = { false }
      $0.diagnostics.takeUnexpectedEnd = { true }
    }
    await store.send(.task)
    await store.send(.reportProblemTapped(context, to: nil))
  }

  /// With no chat to put it in, a report goes nowhere: the phone has no address of its own to send to.
  @Test func aReportWithoutAChatIsNeverSent() async {
    let store = TestStore(initialState: TraceUploadsFeature.State()) {
      TraceUploadsFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.problemReportAccess.isEnabled = { true }
    }
    await store.send(.reportProblemTapped(context, to: nil)) {
      $0.report = .init(id: self.id, context: self.context)
    }
    await store.send(.sendTapped)
  }

  @Test func aSentReportReachesItsChatWithTheReportAttached() async throws {
    let prompts = LockIsolated<[(String, String, [OpenCodeOutgoingAttachment], [OpenCodeFileReference], String, OpenCodeDelivery)]>([])
    let uploads = LockIsolated<[(String?, String, String)]>([])
    let haptics = LockIsolated<[String]>([])
    let copied = LockIsolated<[String]>([])
    let picture = Data([0xFF, 0xD8, 0xFF])
    let clock = TestClock()
    let destination = ProblemReportDestination(server: server, sessionID: "ses_1", directory: "/work/app")
    let store = TestStore(initialState: TraceUploadsFeature.State(crashedLastRun: true)) {
      TraceUploadsFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSince1970: 10_000)
      $0.haptics = .recording(haptics)
      $0.pasteboard.setString = { text in copied.withValue { $0.append(text) } }
      $0.continuousClock = clock
      $0.problemReportCapture.screenshot = { picture }
      $0.diagnostics.timeline = { [event("app_launch", kind: .lifecycle)] }
      $0.diagnostics.previousRunEvents = { [event("previous_run_step", wall: Date(timeIntervalSince1970: 0))] }
      $0.problemReportAccess.isEnabled = { true }
      // The composer's upload, then a prompt that carries the file.
      $0.openCodeClient.uploadFile = { _, directory, url, name in
        AsyncThrowingStream { continuation in
          uploads.withValue { $0.append((directory, name, (try? String(contentsOf: url, encoding: .utf8)) ?? "")) }
          continuation.yield(.finished(path: "/tmp/opencode/uploads/1/\(name)"))
          continuation.finish()
        }
      }
      $0.openCodeClient.sendPrompt = { _, sessionID, text, attachments, files, messageID, delivery in
        prompts.withValue { $0.append((sessionID, text, attachments, files, messageID, delivery)) }
      }
    }

    // Launching sends nothing, even with a crash noted.
    await store.send(.task)
    await store.send(.reportProblemTapped(context, to: destination)) {
      $0.report = .init(id: self.id, context: self.context, destination: destination)
    }
    #expect(prompts.value.isEmpty && uploads.value.isEmpty)
    await store.send(.noteChanged("Composer jumped")) {
      $0.report?.note = "Composer jumped"
    }
    await store.send(.includeScreenshotChanged(true)) {
      $0.report?.includesScreenshot = true
    }
    await store.send(.sendTapped) {
      $0.report?.phase = .sending
    }
    await store.receive(.sentToSession(id: id, true)) {
      $0.crashedLastRun = false
      $0.report?.phase = .sent
      $0.toast = .sentToSession
    }
    #expect(haptics.value == ["confirm", "success"])

    let (sessionID, text, pictures, files, messageID, delivery) = try #require(prompts.value.first)
    #expect(prompts.value.count == 1)
    #expect(sessionID == "ses_1")
    #expect(delivery == .queue)
    #expect(messageID == ProblemReportBuilder.sessionMessageID(id))
    #expect(pictures.map(\.data) == [picture])
    // The message stays short; the full report rides as a file the agent reads with its tools.
    #expect(files == [OpenCodeFileReference(name: "report-00000000.md", mime: "text/markdown", path: "/tmp/opencode/uploads/1/report-00000000.md")])
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    #expect(lines[0].hasPrefix("[problem report 00000000 · "))
    #expect(Array(lines.dropFirst()) == [
      "Sent from Report a Problem in the OpenRho iOS app (Developer Mode). Report ID: 00000000-0000-0000-0000-000000000000",
      "",
      "> Composer jumped",
      "",
      "The full report (device, build, screen, timeline and app log) is attached as report-00000000.md; read it with your file tools.",
    ])
    let (directory, name, attachment) = try #require(uploads.value.first)
    #expect(uploads.value.count == 1)
    #expect(directory == "/work/app")
    #expect(name == "report-00000000.md")
    #expect(attachment.hasPrefix("## OpenRho iOS: "))
    #expect(attachment.contains("> Composer jumped"))
    #expect(attachment.contains("- Screen: Session `ses_1` in opencode-ios"))
    #expect(attachment.contains("## Timeline"))
    #expect(attachment.contains("app_launch"))
    #expect(attachment.contains("## Previous run"))
    #expect(!attachment.contains("://"))
    #expect(!attachment.contains("box.ts.net"))

    await store.send(.copyReportIDTapped) {
      $0.report?.copiedReportID = true
    }
    #expect(copied.value == ["00000000"])
    await store.send(.dismissed) {
      $0.report = nil
    }
    await clock.advance(by: TraceUploadsFeature.toastDuration)
    await store.receive(.toastExpired) {
      $0.toast = nil
    }
  }

  @Test func theReportGoesInlineWhereFilesArentSupportedAndTheComputerIsRemembered() async throws {
    let prompts = LockIsolated<[String]>([])
    let attachmentUploads = LockIsolated(0)
    @Shared(.uploadUnsupportedServerIDs) var unsupported
    defer { $unsupported.withLock { $0 = [] } }
    let destination = ProblemReportDestination(server: server, sessionID: "ses_recent")
    let store = TestStore(initialState: TraceUploadsFeature.State()) {
      TraceUploadsFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSince1970: 10_000)
      $0.haptics = .recording(LockIsolated<[String]>([]))
      $0.continuousClock = ImmediateClock()
      $0.problemReportAccess.isEnabled = { true }
      $0.openCodeClient.uploadFile = { _, _, _, _ in
        attachmentUploads.withValue { $0 += 1 }
        return AsyncThrowingStream { $0.finish(throwing: OpenCodeClientError.uploadsUnsupported) }
      }
      $0.openCodeClient.sendDeliveredPrompt = { _, _, text, _ in
        prompts.withValue { $0.append(text) }
        return "msg_1"
      }
    }

    for (index, report) in [id, UUID(uuidString: "00000000-0000-0000-0000-000000000001")!].enumerated() {
      await store.send(.reportProblemTapped(context, to: destination)) {
        $0.report = .init(id: report, context: self.context, destination: destination)
      }
      await store.send(.sendTapped) {
        $0.report?.phase = .sending
      }
      // Remembered, so the next report to this computer doesn't try to attach.
      if index == 0 { await store.receive(.uploadsUnsupported(serverID: server.persistenceID)) }
      await store.receive(.sentToSession(id: report, true)) {
        $0.report?.phase = .sent
        $0.toast = .sentToSession
      }
      await store.receive(.toastExpired) {
        $0.toast = nil
      }
      await store.send(.dismissed) {
        $0.report = nil
      }
    }
    #expect(attachmentUploads.value == 1)
    #expect(prompts.value.count == 2)
    #expect(prompts.value.allSatisfy { $0.contains("## OpenRho iOS: Problem report") })
  }

  /// A one-off failure isn't remembered as unsupported, and the report still arrives.
  @Test func aFailedAttachmentUploadSendsTheReportInline() async throws {
    let prompts = LockIsolated<[String]>([])
    let destination = ProblemReportDestination(server: server, sessionID: "ses_1", directory: "/work/app")
    let store = TestStore(initialState: TraceUploadsFeature.State()) {
      TraceUploadsFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSince1970: 10_000)
      $0.haptics = .recording(LockIsolated<[String]>([]))
      $0.continuousClock = ImmediateClock()
      $0.problemReportAccess.isEnabled = { true }
      $0.openCodeClient.uploadFile = { _, _, _, _ in
        AsyncThrowingStream { $0.finish(throwing: OpenCodeClientError(message: "The server returned HTTP 500.", statusCode: 500)) }
      }
      $0.openCodeClient.sendDeliveredPrompt = { _, _, text, _ in
        prompts.withValue { $0.append(text) }
        return "msg_1"
      }
    }

    await store.send(.reportProblemTapped(context, to: destination)) {
      $0.report = .init(id: self.id, context: self.context, destination: destination)
    }
    await store.send(.sendTapped) {
      $0.report?.phase = .sending
    }
    await store.receive(.sentToSession(id: id, true)) {
      $0.report?.phase = .sent
      $0.toast = .sentToSession
    }
    await store.receive(.toastExpired) {
      $0.toast = nil
    }
    #expect(prompts.value.count == 1)
    #expect(prompts.value[0].contains("## OpenRho iOS: Problem report"))
  }

  @Test func closingWhileTheReportIsStillSendingCancelsItAndTryAgainWaits() async {
    let (gate, _) = AsyncStream<Void>.makeStream()
    let started = LockIsolated(0)
    let destination = ProblemReportDestination(server: server, sessionID: "ses_1")
    let store = TestStore(initialState: TraceUploadsFeature.State()) {
      TraceUploadsFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSince1970: 10_000)
      $0.haptics = .recording(LockIsolated<[String]>([]))
      $0.continuousClock = ImmediateClock()
      $0.problemReportAccess.isEnabled = { true }
      $0.openCodeClient.uploadFile = { _, _, _, name in
        AsyncThrowingStream { $0.yield(.finished(path: "/tmp/\(name)")); $0.finish() }
      }
      $0.openCodeClient.sendPrompt = { _, _, _, _, _, _, _ in
        started.withValue { $0 += 1 }
        for await _ in gate { break }
      }
    }

    await store.send(.reportProblemTapped(context, to: destination)) {
      $0.report = .init(id: self.id, context: self.context, destination: destination)
    }
    await store.send(.sendTapped) {
      $0.report?.phase = .sending
    }
    while started.value == 0 { await Task.yield() }
    await store.send(.tryAgainTapped)
    await store.send(.dismissed) {
      $0.report = nil
    }
    await store.finish()
    #expect(started.value == 1)
  }

  @Test func aChatThatCantBeReachedSaysSoAndTryAgainSendsTheSameMessage() async {
    let haptics = LockIsolated<[String]>([])
    let messageIDs = LockIsolated<[String]>([])
    let destination = ProblemReportDestination(server: server, sessionID: "ses_1")
    let store = TestStore(initialState: TraceUploadsFeature.State()) {
      TraceUploadsFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date.now = Date(timeIntervalSince1970: 10_000)
      $0.haptics = .recording(haptics)
      $0.continuousClock = ImmediateClock()
      $0.problemReportAccess.isEnabled = { true }
      $0.openCodeClient.uploadFile = { _, _, _, name in
        AsyncThrowingStream { $0.yield(.finished(path: "/tmp/\(name)")); $0.finish() }
      }
      $0.openCodeClient.sendPrompt = { _, _, _, _, _, messageID, _ throws(OpenCodeClientError) in
        let attempt = messageIDs.withValue { $0.append(messageID); return $0.count }
        if attempt == 1 { throw OpenCodeClientError(message: "Session not found.", statusCode: 404) }
      }
    }

    await store.send(.reportProblemTapped(context, to: destination)) {
      $0.report = .init(id: self.id, context: self.context, destination: destination)
    }
    await store.send(.sendTapped) {
      $0.report?.phase = .sending
    }
    await store.receive(.sentToSession(id: id, false)) {
      $0.report?.phase = .failed
      $0.toast = .sessionFailed
    }
    await store.receive(.toastExpired) {
      $0.toast = nil
    }
    await store.send(.tryAgainTapped) {
      $0.report?.phase = .sending
    }
    await store.receive(.sentToSession(id: id, true)) {
      $0.report?.phase = .sent
      $0.toast = .sentToSession
    }
    await store.receive(.toastExpired) {
      $0.toast = nil
    }
    #expect(haptics.value == ["confirm", "error", "confirm", "success"])
    // The same ID both times, so the computer admits the report once.
    #expect(messageIDs.value == Array(repeating: ProblemReportBuilder.sessionMessageID(id), count: 2))
  }

  @Test func theReportGoesToItsSessionElseTheMostRecentOne() {
    let older = OpenCodeSession(id: "ses_old", title: "Old", projectID: "p", directory: "/w", updatedAt: .init(timeIntervalSince1970: 100))
    let newer = OpenCodeSession(id: "ses_new", title: "New", projectID: "p", directory: "/w", updatedAt: .init(timeIntervalSince1970: 200))
    var child = OpenCodeSession(id: "ses_child", title: "Child", projectID: "p", directory: "/w", updatedAt: .init(timeIntervalSince1970: 300))
    child.parentID = "ses_new"
    let state = HomeFeature.State(server: server, snapshot: .init(projects: [], sessions: [older, child, newer], activeSessionIDs: []))
    #expect(state.problemReportDestination(for: context) == .init(server: server, sessionID: "ses_1"))
    #expect(state.problemReportDestination(for: .init(screen: "Home")) == .init(server: server, sessionID: "ses_new", directory: "/w"))
    // A subagent's report never posts into the subagent.
    #expect(state.problemReportDestination(for: .init(sessionID: "ses_child", screen: "Subagent session")) == .init(server: server, sessionID: "ses_new", directory: "/w"))
    var running = state
    running.activeSessionParents = ["ses_worker": "ses_old"]
    #expect(running.problemReportDestination(for: .init(sessionID: "ses_worker", screen: "Subagent session")) == .init(server: server, sessionID: "ses_new", directory: "/w"))
    let empty = HomeFeature.State(server: server, snapshot: .init(projects: [], sessions: [], activeSessionIDs: []))
    #expect(empty.problemReportDestination(for: .init(screen: "Home")) == nil)
  }

  @Test func noReportOutputCarriesTheServerAddressOrUsername() throws {
    let secret = OpenCodeServer(url: "https://secret-box.ts.net:4096", username: "kituser", password: "pw")
    let home = HomeFeature.State(server: secret, snapshot: .init(projects: [], sessions: [], activeSessionIDs: []))
    let fromHome = home.problemReportContext
    #expect(fromHome.serverID == ShareConversation.serverKey(for: secret.persistenceID))
    let device = ProblemReportDevice(appVersion: "0.1.0", build: "37", distribution: "TestFlight", system: "iOS 26.0", model: "iPhone18,2")
    // An older caller's raw persistence ID is hashed too.
    for serverID in [fromHome.serverID, secret.persistenceID] {
      var reportContext = self.context
      reportContext.serverID = serverID
      let bundle = ProblemReportBuilder.make(
        id: id, note: "note", context: reportContext, device: device, now: Date(timeIntervalSince1970: 1_000),
        events: [event("app_launch", kind: .lifecycle)], screenshot: nil
      )
      var raw = bundle
      raw.report.context.serverID = secret.persistenceID
      let outputs = [
        ProblemReportBuilder.summary(bundle.report, hasScreenshot: false),
        ProblemReportBuilder.summary(raw.report, hasScreenshot: false),
        ProblemReportBuilder.sessionMessage(bundle),
        ProblemReportBuilder.sessionMessage(raw),
        ProblemReportBuilder.attachment(bundle),
        ProblemReportBuilder.attachment(raw),
      ]
      for output in outputs {
        #expect(!output.contains("://"), "\(output)")
        #expect(!output.contains(":\\/\\/"), "\(output)")
        #expect(!output.contains("kituser"))
        #expect(!output.contains("secret-box"))
      }
    }
  }
}
