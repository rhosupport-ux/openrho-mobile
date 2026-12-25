#if !APP_STORE
import ComposableArchitecture
import Foundation
import Sharing

/// Developer Mode problem reports (`Report a Problem` in the session menu).
/// Nothing leaves the phone unless the person presses Send, and then it goes
/// into their own chat on their own computer, nowhere else. A crash on the
/// previous run is noted locally at launch so the next report includes it.
@Reducer
struct TraceUploadsFeature {
  /// A debugger stop or a UI test's terminate looks like a crash, so debug
  /// builds treat one as a crash only when a lab asks.
  nonisolated static var reportsCrashes: Bool {
#if DEBUG
    ProcessInfo.processInfo.arguments.contains("-lab-crash-report")
#else
    true
#endif
  }

  static let retryPolicy: RetryPolicy = .send

  @ObservableState
  struct State: Equatable {
    /// True when the previous run ended unexpectedly in the foreground,
    /// so the next report sent includes the previous run's timeline.
    var crashedLastRun = false
    var report: Report?
    /// Whether the report reached its session, shown for a moment over the
    /// sheet, or over Home once the sheet is closed.
    var toast: Toast?

    enum Toast: Equatable {
      case sentToSession
      case sessionFailed

      var message: String {
        switch self {
        case .sentToSession: "Sent to session"
        case .sessionFailed: "Couldn’t send to session"
        }
      }
    }

    struct Report: Equatable, Identifiable {
      var id: UUID
      var context: ProblemReportContext
      /// The session the report is sent into, on this Home's server; nil when it has none.
      var destination: ProblemReportDestination?
      var note = ""
      var includesScreenshot = false
      var phase: Phase = .composing
      var copiedReportID = false

      enum Phase: Equatable {
        case composing
        case sending
        case sent
        case failed
      }

      var shortID: String { ProblemReport.shortID(id) }
    }

    static var summaryLine: String {
      "App logs from the last \(DiagnosticsRecorder.retentionMinutes) minutes, this chat’s ID, app version and device model. It goes into your own chat, nowhere else."
    }

    /// No chat on this computer can take the report.
    static let nowhereLine = "There is no chat to send this to yet. You can share the log from Settings, Developer, Troubleshooting."
  }

  enum Action: Equatable {
    case task
    case reportProblemTapped(ProblemReportContext, to: ProblemReportDestination?)
    case noteChanged(String)
    case includeScreenshotChanged(Bool)
    case sendTapped
    case tryAgainTapped
    case copyReportIDTapped
    case cancelTapped
    case dismissed
    case sentToSession(id: UUID, Bool)
    case uploadsUnsupported(serverID: String)
    case toastExpired
  }

  nonisolated enum CancelID: Hashable, Sendable {
    case upload
    case toast
  }

  static let toastDuration: Duration = .seconds(2.5)

  @Dependency(\.uuid) var uuid
  @Dependency(\.date.now) var now
  @Dependency(\.diagnostics) var diagnostics
  @Dependency(\.problemReportCapture) var capture
  @Dependency(\.problemReportAccess) var access
  @Dependency(\.haptics) var haptics
  @Dependency(\.pasteboard) var pasteboard
  @Dependency(\.openCodeClient) var openCodeClient
  @Dependency(\.continuousClock) var clock

  var body: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .task:
        if Self.reportsCrashes, diagnostics.takeUnexpectedEnd() {
          state.crashedLastRun = true
        }
        return .none

      case let .reportProblemTapped(context, destination):
        guard access.isEnabled() else { return .none }
        state.report = State.Report(id: uuid(), context: context, destination: destination)
        return .none

      case let .noteChanged(note):
        guard state.report?.phase == .composing || state.report?.phase == .failed else { return .none }
        state.report?.note = note
        return .none

      case let .includeScreenshotChanged(isOn):
        guard state.report?.phase == .composing || state.report?.phase == .failed else { return .none }
        state.report?.includesScreenshot = isOn
        return .none

      case .sendTapped, .tryAgainTapped:
        return sendReport(&state)

      case let .sentToSession(id, ok):
        if ok { state.crashedLastRun = false }
        if state.report?.id == id { state.report?.phase = ok ? .sent : .failed }
        state.toast = ok ? .sentToSession : .sessionFailed
        haptics.play(ok ? .success : .error)
        return .run { [clock] send in
          try await clock.sleep(for: Self.toastDuration)
          await send(.toastExpired)
        }
        .cancellable(id: CancelID.toast, cancelInFlight: true)

      case let .uploadsUnsupported(serverID):
        @Shared(.uploadUnsupportedServerIDs) var unsupported
        if !unsupported.contains(serverID) { $unsupported.withLock { _ = $0.insert(serverID) } }
        return .none

      case .toastExpired:
        state.toast = nil
        return .none

      case .copyReportIDTapped:
        guard let shortID = state.report?.shortID, state.report?.phase == .sent else { return .none }
        state.report?.copiedReportID = true
        haptics.play(.tap)
        return .run { [pasteboard] _ in
          await pasteboard.setString(shortID)
        }

      case .cancelTapped, .dismissed:
        guard state.report != nil else { return .none }
        state.report = nil
        return .cancel(id: CancelID.upload)
      }
    }
  }

  private func sendReport(_ state: inout State) -> Effect<Action> {
    guard access.isEnabled(),
          var report = state.report,
          let destination = report.destination,
          report.phase == .composing || report.phase == .failed
    else { return .none }
    report.phase = .sending
    report.copiedReportID = false
    state.report = report
    haptics.play(.confirm)
    let snapshot = report
    @Shared(.uploadUnsupportedServerIDs) var unsupported
    let attaches = !unsupported.contains(destination.server.persistenceID)
    let crashedLastRun = state.crashedLastRun
    let at = now
    return .run { [diagnostics, capture, openCodeClient] send in
      let screenshot = snapshot.includesScreenshot ? await capture.screenshot() : nil
      let bundle = await ProblemReportsBuild.make(
        id: snapshot.id,
        note: snapshot.note,
        crashedLastRun: crashedLastRun,
        context: snapshot.context,
        now: at,
        screenshot: screenshot,
        diagnostics: diagnostics
      )
      let shortID = ProblemReport.shortID(snapshot.id)
      let text: String
      var files: [OpenCodeFileReference] = []
      // The full report goes as a file, through the composer's upload, so
      // the agent reads it with its tools; inline when the server can't.
      let attached = attaches ? await Self.uploadAttachment(bundle, to: destination, client: openCodeClient) : .failed
      switch attached {
      case let .uploaded(file):
        files = [file]
        text = ProblemReportBuilder.sessionMessageWithAttachment(bundle)
      case .unsupported, .failed:
        if case .unsupported = attached {
          await send(.uploadsUnsupported(serverID: destination.server.persistenceID))
        }
        text = ProblemReportBuilder.sessionMessage(bundle)
      }
      let pictures = bundle.files[ProblemReportBundle.File.screenshot].map {
        [OpenCodeOutgoingAttachment(data: $0, mime: "image/jpeg", name: ProblemReportBundle.File.screenshot)]
      } ?? []
      // Made from the report's ID, so the server admits it once however often it's sent.
      let messageID = ProblemReportBuilder.sessionMessageID(snapshot.id)
      let sent: Result<String, OpenCodeClientError> = await NetworkRetry.$policy.withValue(NetworkRetry.currentPolicy(default: Self.retryPolicy)) {
        do throws(OpenCodeClientError) {
          return .success(try await openCodeClient.sendPromptConfirming(destination.server, destination.sessionID, text, .queue, files: files, attachments: pictures, messageID: messageID))
        } catch {
          return .failure(error)
        }
      }
      switch sent {
      case let .success(messageID):
        AppLog.send.info("Problem report \(shortID) sent to \(destination.sessionID) as \(messageID): \(text.count) characters, \(files.count) files")
      case let .failure(error):
        AppLog.send.error("Problem report \(shortID) couldn’t reach \(destination.sessionID): \(error.logSummary)")
      }
      await send(.sentToSession(id: snapshot.id, (try? sent.get()) != nil))
    }
    .cancellable(id: CancelID.upload, cancelInFlight: true)
  }

  enum Attachment: Sendable {
    case uploaded(OpenCodeFileReference)
    case unsupported
    case failed
  }

  /// Writes the report to a temporary file and uploads it to the session's
  /// directory the way the composer uploads a file from the + menu.
  private static func uploadAttachment(
    _ bundle: ProblemReportBundle,
    to destination: ProblemReportDestination,
    client: OpenCodeClient
  ) async -> Attachment {
    let name = ProblemReportBuilder.attachmentName(bundle.report)
    let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)-\(name)")
    defer { try? FileManager.default.removeItem(at: url) }
    guard (try? Data(ProblemReportBuilder.attachment(bundle).utf8).write(to: url, options: .atomic)) != nil else { return .failed }
    do {
      for try await event in client.uploadFile(destination.server, destination.directory, url, name) {
        if case let .finished(path) = event, !path.isEmpty {
          return .uploaded(OpenCodeFileReference(name: name, mime: "text/markdown", path: path))
        }
      }
    } catch {
      let unsupported = (error as? OpenCodeClientError)?.isUnsupported == true
      AppLog.send.error("Problem report \(bundle.report.shortID) attachment \(unsupported ? "unsupported" : "failed"); sending inline")
      return unsupported ? .unsupported : .failed
    }
    return .failed
  }
}

nonisolated enum ProblemReportsBuild {
  /// Off the main actor: the timeline and the previous run can be a few hundred KB.
  @concurrent
  static func make(
    id: UUID,
    note: String = "",
    crashedLastRun: Bool = false,
    context: ProblemReportContext,
    device: ProblemReportDevice? = nil,
    now: Date,
    screenshot: Data?,
    diagnostics: DiagnosticsClient
  ) async -> ProblemReportBundle {
    var resolvedDevice = device ?? ProblemReportDevice.current
    if device == nil {
      resolvedDevice.liveActivities = diagnostics.liveActivities()
    }
    return ProblemReportBuilder.make(
      id: id,
      note: note,
      crashedLastRun: crashedLastRun,
      context: context,
      device: resolvedDevice,
      now: now,
      events: diagnostics.timeline(),
      appLog: diagnostics.appLog(),
      previousRun: diagnostics.previousRunEvents(),
      screenshot: screenshot,
      motionJumps: diagnostics.motionJumps()
    )
  }
}

/// Where a report is sent: its session, or Home's most recent one, on
/// Home's server.
nonisolated struct ProblemReportDestination: Equatable, Sendable {
  var server: OpenCodeServer
  var sessionID: String
  /// The session's directory, where the attachment uploads (as the composer's do).
  var directory: String? = nil
}

/// Whether this phone offers Report a Problem at all.
nonisolated struct ProblemReportAccess: Sendable {
  var isEnabled: @Sendable () -> Bool
}

nonisolated extension ProblemReportAccess: DependencyKey {
  static let liveValue = Self(isEnabled: { DeveloperMode.isEnabled })
  static let testValue = Self(isEnabled: { false })
}

nonisolated extension DependencyValues {
  var problemReportAccess: ProblemReportAccess {
    get { self[ProblemReportAccess.self] }
    set { self[ProblemReportAccess.self] = newValue }
  }
}

/// The app window at the moment of a report, as a JPEG.
nonisolated struct ProblemReportCapture: Sendable {
  var screenshot: @Sendable () async -> Data?
}

nonisolated extension ProblemReportCapture: DependencyKey {
  static let liveValue = Self(screenshot: { await ScreenCaptureFeedback.capture(in: WindowSnapshot.keyWindow?.windowScene, optional: { WindowSnapshot.jpeg() }) })
  static let testValue = Self(screenshot: { nil })
}

nonisolated extension DependencyValues {
  var problemReportCapture: ProblemReportCapture {
    get { self[ProblemReportCapture.self] }
    set { self[ProblemReportCapture.self] = newValue }
  }
}
#endif
