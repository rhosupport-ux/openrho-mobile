import SwiftUI
import WebKit

/// A 3D print file (`.stl`), turning: a finger turns it, two come closer. Drawn by `stl-viewer.html`, the same
/// code the desktop draws it with. What it can't draw goes to Quick Look, like any other document.
struct StlPreview: View {
  let url: URL
  @State private var failed = false

  static func canShow(_ url: URL) -> Bool { url.pathExtension.lowercased() == "stl" }

  /// The page takes the file as one text, which costs several times its size in memory for a moment.
  nonisolated static let largestFile = 40 * 1024 * 1024

  var body: some View {
    if failed {
      QuickLookPreview(url: url)
    } else {
      StlWebView(url: url) { failed = true }
        .accessibilityIdentifier("agent-file-stl")
    }
  }

  /// The file as the page's call takes it, or nil when it is too large or gone.
  @concurrent nonisolated static func script(for url: URL) async -> String? {
    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= largestFile,
          let data = try? Data(contentsOf: url)
    else { return nil }
    return "window.showStl('\(data.base64EncodedString())'); true"
  }
}

private struct StlWebView: UIViewRepresentable {
  let url: URL
  let onFail: () -> Void

  func makeCoordinator() -> Coordinator { Coordinator(url: url, onFail: onFail) }

  func makeUIView(context: Context) -> WKWebView {
    let configuration = WKWebViewConfiguration()
    configuration.websiteDataStore = .nonPersistent()
    // The page speaks to its app by this name.
    configuration.userContentController.addUserScript(WKUserScript(
      source: "window.ReactNativeWebView = { postMessage: (text) => webkit.messageHandlers.stl.postMessage(text) }",
      injectionTime: .atDocumentStart, forMainFrameOnly: true
    ))
    configuration.userContentController.add(context.coordinator, name: "stl")
    let webView = WKWebView(frame: .zero, configuration: configuration)
    webView.navigationDelegate = context.coordinator
    webView.isOpaque = false
    webView.backgroundColor = .clear
    webView.scrollView.isScrollEnabled = false
    webView.scrollView.contentInsetAdjustmentBehavior = .never
    webView.isInspectable = false
    if let page = Bundle.main.url(forResource: "stl-viewer", withExtension: "html"), let html = try? String(contentsOf: page, encoding: .utf8) {
      webView.loadHTMLString(html, baseURL: nil)
    } else {
      Task { onFail() }
    }
    return webView
  }

  func updateUIView(_ webView: WKWebView, context: Context) {}

  /// The page holds a drawing context, and a phone has only a few; the handler would keep the coordinator alive.
  static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
    webView.evaluateJavaScript("window.stopStl(); true")
    webView.configuration.userContentController.removeScriptMessageHandler(forName: "stl")
  }

  final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    nonisolated deinit {}  // swiftlang/swift#88036; see ConnectionMonitor
    private let url: URL
    private let onFail: () -> Void

    init(url: URL, onFail: @escaping () -> Void) {
      self.url = url
      self.onFail = onFail
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
      switch StlMessage(message.body) {
      case .ready:
        let webView = message.webView
        Task {
          guard let script = await StlPreview.script(for: url) else { return onFail() }
          _ = try? await webView?.evaluateJavaScript(script)
        }
      case .failed: onFail()
      case .shown, nil: break
      }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
      // Only the page itself, which is loaded from a string.
      navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onFail() }
  }
}

/// What the page tells the app.
nonisolated enum StlMessage: Equatable {
  case ready, shown, failed

  init?(_ body: Any) {
    guard let text = body as? String, let message = try? JSONDecoder().decode([String: OpenCodeJSONValue].self, from: Data(text.utf8)) else { return nil }
    switch message["t"] {
    case .string("ready"): self = .ready
    case .string("shown"): self = .shown
    case .string("failed"): self = .failed
    default: return nil
    }
  }
}
