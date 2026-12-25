import CryptoKit
import Network
import WebKit
import XCTest
@testable import RelayGreeting

final class RelayGreetingTests: XCTestCase {
  let host = ProcessInfo.processInfo.environment["RELAY_HOST"] ?? "lab.proof.pair.sunsponge.tech"
  /// The same five kinds of session as the app's live pools (OpenCodeTransport.make).
  func session(_ change: (URLSessionConfiguration) -> Void = { _ in }, greeting: Bool = true) -> URLSession {
    let configuration = URLSessionConfiguration.default
    configuration.httpMaximumConnectionsPerHost = 12
    configuration.waitsForConnectivity = false
    change(configuration)
    if greeting { RelayGreeting.add(to: configuration) }
    return URLSession(configuration: configuration)
  }
  func ask(_ path: String) -> URLRequest {
    var request = URLRequest(url: URL(string: "https://\(host)\(path)")!)
    request.setValue("Bearer lab", forHTTPHeaderField: "Authorization")
    return request
  }

  func testAPage() async throws {
    let session = session()
    for _ in 0..<5 {
      let (data, response) = try await session.data(for: ask("/hello"))
      XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
      XCTAssertEqual(String(decoding: data, as: UTF8.self), "hello from the computer")
    }
  }

  func testARedirect() async throws {
    let (data, response) = try await session().data(for: ask("/away"))
    XCTAssertEqual(String(decoding: data, as: UTF8.self), "hello from the computer")
    XCTAssertEqual(response.url?.path, "/hello")
  }

  func testAnUploadArrivesWhole() async throws {
    let bytes = Data((0..<(5 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    let sum = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    var request = ask("/upload")
    request.httpMethod = "POST"
    let (sent, _) = try await session().upload(for: request, from: bytes)
    XCTAssertTrue(String(decoding: sent, as: UTF8.self).contains(sum), String(decoding: sent, as: UTF8.self))
    request.httpBody = bytes
    let (posted, _) = try await session().data(for: request)
    XCTAssertTrue(String(decoding: posted, as: UTF8.self).contains(sum))
    XCTAssertTrue(String(decoding: posted, as: UTF8.self).contains("Bearer lab"))
  }

  func testABigFile() async throws {
    let (data, _) = try await session { $0.urlCache = nil }.data(for: ask("/big"))
    XCTAssertEqual(data.count, 20 << 20)
  }

  func testEventsArriveOneByOne() async throws {
    let (bytes, _) = try await session { $0.timeoutIntervalForRequest = 90 }.bytes(for: ask("/events"))
    var times: [Date] = []
    for try await line in bytes.lines where line.hasPrefix("data:") { times.append(Date()) }
    XCTAssertEqual(times.count, 5)
    XCTAssertGreaterThan(times.last!.timeIntervalSince(times.first!), 1, "they came in one lump")
  }

  func testAWebSocket() async throws {
    let socket = RelayGreeting.webSocket(URL(string: "wss://\(host)/ws")!, headers: [("Authorization", "Bearer lab")])
    let heard = expectation(description: "an answer")
    socket.stateUpdateHandler = { print("RELAY websocket \($0)") }
    socket.start(queue: .main)
    let context = NWConnection.ContentContext(identifier: "text", metadata: [NWProtocolWebSocket.Metadata(opcode: .text)])
    socket.send(content: Data("are you there".utf8), contentContext: context, completion: .contentProcessed { _ in })
    socket.receiveMessage { data, _, _, _ in
      XCTAssertEqual(data.map { String(decoding: $0, as: UTF8.self) }, "are you there")
      heard.fulfill()
    }
    await fulfillment(of: [heard], timeout: 20)
    socket.cancel()
  }

  func testManyAtOnce() async throws {
    let session = session()
    let request = ask("/hello")
    let good = try await withThrowingTaskGroup(of: Int.self) { group in
      for _ in 0..<12 { group.addTask { try await session.data(for: request).0.count } }
      return try await group.reduce(0) { $0 + ($1 == 23 ? 1 : 0) }
    }
    XCTAssertEqual(good, 12)
  }

  func testStoppingAStreamStopsIt() async throws {
    let session = session()
    let request = ask("/events")
    let task = Task { for try await _ in try await session.bytes(for: request).0.lines {} }
    try await Task.sleep(for: .milliseconds(600))
    task.cancel()
    do { try await task.value; XCTFail("it went on to the end") } catch {}
  }

  func testWithoutTheGreetingNothingAnswers() async {
    do {
      let (data, _) = try await session(greeting: false).data(for: ask("/hello"))
      XCTFail("an ordinary program got \(data.count) bytes")
    } catch { print("RELAY plain URLSession says: \((error as NSError).code) \(error.localizedDescription)") }
  }

  @MainActor func testThePhonesOwnBrowserGetsNothing() async {
    final class Watch: NSObject, WKNavigationDelegate {
      var end: ((String) -> Void)?
      func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) { end?("A PAGE") }
      func webView(_ view: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { end?("nothing: \((error as NSError).code)") }
    }
    let watch = Watch(), view = WKWebView(), done = expectation(description: "ended")
    var said = ""
    watch.end = { said = $0; done.fulfill() }
    view.navigationDelegate = watch
    view.load(URLRequest(url: URL(string: "https://\(host)/hello")!))
    await fulfillment(of: [done], timeout: 60)
    print("RELAY WKWebView says: \(said)")
    XCTAssertTrue(said.hasPrefix("nothing"), said)
  }
}
