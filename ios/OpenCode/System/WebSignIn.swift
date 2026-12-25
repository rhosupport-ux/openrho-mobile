import AuthenticationServices
import Dependencies
import UIKit

/// iOS's own sign-in sheet (`ASWebAuthenticationSession`): the page opens
/// over the app with Safari's cookies, and comes back on `openrho://`.
nonisolated struct WebSignInClient: Sendable {
  enum Outcome: Equatable, Sendable {
    case returned(URL)
    /// The person closed the sheet.
    case cancelled
    /// The sheet couldn't open.
    case failed
  }

  var open: @Sendable (URL) async -> Outcome
}

nonisolated extension WebSignInClient: DependencyKey {
  static let liveValue = Self { url in await WebSignInSession().run(url) }
  static let testValue = Self { _ in .failed }
}

nonisolated extension DependencyValues {
  var webSignIn: WebSignInClient {
    get { self[WebSignInClient.self] }
    set { self[WebSignInClient.self] = newValue }
  }
}

@MainActor
private final class WebSignInSession: NSObject, ASWebAuthenticationPresentationContextProviding {
  nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
  private var session: ASWebAuthenticationSession?
  private var window: UIWindow?
  private var continuation: CheckedContinuation<WebSignInClient.Outcome, Never>?

  func run(_ url: URL) async -> WebSignInClient.Outcome {
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    window = ActiveScene.window(windows.first(where: \.isKeyWindow) ?? windows.first)
    guard window != nil else { return .failed }
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        self.continuation = continuation
        let session = ASWebAuthenticationSession(url: url, callback: .customScheme("openrho")) { @Sendable returned, error in
          let outcome: WebSignInClient.Outcome = if let returned {
            .returned(returned)
          } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
            .cancelled
          } else {
            .failed
          }
          Task { @MainActor in self.finish(outcome) }
        }
        session.presentationContextProvider = self
        self.session = session
        if !session.start() { finish(.failed) }
      }
    } onCancel: {
      Task { @MainActor in
        self.session?.cancel()
        self.finish(.cancelled)
      }
    }
  }

  /// The first answer wins: a cancel may or may not also call the session's handler.
  private func finish(_ outcome: WebSignInClient.Outcome) {
    continuation?.resume(returning: outcome)
    continuation = nil
    session = nil
  }

  func presentationAnchor(for _: ASWebAuthenticationSession) -> ASPresentationAnchor {
    window!
  }
}
