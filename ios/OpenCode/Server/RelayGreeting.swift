import Foundation
import Network

/// Our relay passes a phone to its computer only when the connection says `rho/1` as its protocol, and nothing beside
/// it. A browser cannot say it, so no page can ever be opened there. URLSession has no setting for that name, so for
/// the relay's names only, a URLProtocol carries its requests over Network.framework, which has one. Inside is
/// ordinary HTTP/1.1, and the certificate is checked by the system as always.
public nonisolated enum RelayGreeting {
  public static let name = "rho/1"
  static let domain = ".pair.sunsponge.tech"

  public static func covers(_ host: String?) -> Bool { host?.lowercased().hasSuffix(domain) ?? false }

  static func tls() -> NWProtocolTLS.Options {
    let tls = NWProtocolTLS.Options()
    sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, name)
    return tls
  }

  /// Puts the relay's names of this session on our own way; every other host is untouched.
  public static func add(to configuration: URLSessionConfiguration) {
    configuration.protocolClasses = [RelayLoader.self] + (configuration.protocolClasses ?? [])
  }

  /// A WebSocket to a computer: URLSession's own cannot be given the greeting, Network.framework's can.
  public static func webSocket(_ url: URL, headers: [(String, String)] = []) -> NWConnection {
    let parameters = NWParameters(tls: tls(), tcp: NWProtocolTCP.Options())
    let socket = NWProtocolWebSocket.Options()
    socket.autoReplyPing = true
    socket.setAdditionalHeaders(headers.map { (name: $0.0, value: $0.1) })
    parameters.defaultProtocolStack.applicationProtocols.insert(socket, at: 0)
    return NWConnection(to: .url(url), using: parameters)
  }
}

/// One request, one connection. Everything runs on its own serial queue.
nonisolated final class RelayLoader: URLProtocol, @unchecked Sendable {
  private let queue = DispatchQueue(label: "ai.rhobear.relay-loader")
  private var connection: NWConnection?
  private var buffer = Data()
  private var over = false
  private enum Body { case head, none, length(Int), chunkSize, chunk(Int), chunkEnd, trailer, untilClose }
  private var state = Body.head

  override class func canInit(with request: URLRequest) -> Bool {
    request.url?.scheme?.lowercased() == "https" && RelayGreeting.covers(request.url?.host)
  }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() { queue.async { self.open() } }
  override func stopLoading() { queue.async { self.over = true; self.connection?.cancel() } }

  private func fail(_ code: URLError.Code, _ why: Error? = nil) {
    guard !over else { return }
    over = true
    connection?.cancel()
    client?.urlProtocol(self, didFailWithError: URLError(code, userInfo: why.map { [NSUnderlyingErrorKey: $0] } ?? [:]))
  }

  private func finish() {
    guard !over else { return }
    over = true
    connection?.cancel()
    client?.urlProtocolDidFinishLoading(self)
  }

  private func open() {
    guard !over, let url = request.url, let host = url.host else { return fail(.badURL) }
    let port = NWEndpoint.Port(rawValue: UInt16(url.port ?? 443)) ?? .https
    let tcp = NWProtocolTCP.Options()
    tcp.noDelay = true
    let connection = NWConnection(host: .init(host), port: port, using: NWParameters(tls: RelayGreeting.tls(), tcp: tcp))
    self.connection = connection
    connection.stateUpdateHandler = { [weak self] state in
      guard let self else { return }
      switch state {
      case .ready: self.send(url, host)
      case .waiting(let error): self.fail(.cannotConnectToHost, error)
      case .failed(let error): self.fail(.secureConnectionFailed, error)
      default: break
      }
    }
    connection.start(queue: queue)
  }

  private func send(_ url: URL, _ host: String) {
    let parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
    var target = parts?.percentEncodedPath ?? ""
    if target.isEmpty { target = "/" }
    if let query = parts?.percentEncodedQuery { target += "?" + query }
    var headers = request.allHTTPHeaderFields ?? [:]
    // A URLProtocol hands over the bytes as they are, so nothing may come packed.
    for name in headers.keys where ["host", "connection", "accept-encoding", "transfer-encoding"].contains(name.lowercased()) {
      headers[name] = nil
    }
    let length = headers.first { $0.key.lowercased() == "content-length" }?.value
    let stream = request.httpBody == nil ? request.httpBodyStream : nil
    if let body = request.httpBody, length == nil { headers["Content-Length"] = String(body.count) }
    let chunked = stream != nil && length == nil
    if chunked { headers["Transfer-Encoding"] = "chunked" }
    var head = "\(request.httpMethod ?? "GET") \(target) HTTP/1.1\r\nHost: \(host)\(url.port.map { ":\($0)" } ?? "")\r\nConnection: close\r\nAccept-Encoding: identity\r\n"
    for (name, value) in headers where !(name + value).contains(where: { $0.isNewline }) { head += "\(name): \(value)\r\n" }
    connection?.send(content: Data((head + "\r\n").utf8) + (request.httpBody ?? Data()), completion: .contentProcessed { [weak self] error in
      guard let self else { return }
      if let error { return self.fail(.networkConnectionLost, error) }
      if let stream { stream.open(); self.pump(stream, chunked) }
    })
    receive()
  }

  /// The next piece goes out only when the last one is taken, so a big upload never sits in memory.
  private func pump(_ stream: InputStream, _ chunked: Bool) {
    guard !over else { return stream.close() }
    var piece = [UInt8](repeating: 0, count: 64 * 1024)
    let count = stream.read(&piece, maxLength: piece.count)
    if count < 0 { stream.close(); return fail(.requestBodyStreamExhausted, stream.streamError) }
    var data = Data(piece.prefix(count))
    if chunked { data = Data((String(count, radix: 16) + "\r\n").utf8) + data + Data("\r\n".utf8) }
    if count == 0 { stream.close() }
    guard !data.isEmpty else { return }
    connection?.send(content: data, completion: .contentProcessed { [weak self] error in
      if let error { self?.fail(.networkConnectionLost, error) } else if count > 0 { self?.pump(stream, chunked) }
    })
  }

  private func receive() {
    connection?.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, ended, error in
      guard let self, !self.over else { return }
      if let data { self.buffer.append(data); self.read() }
      guard !self.over else { return }
      if ended || error != nil {
        if case .untilClose = self.state, error == nil { return self.finish() }
        return self.fail(.networkConnectionLost, error)
      }
      self.receive()
    }
  }

  private func line() -> String? {
    guard let end = buffer.range(of: Data("\r\n".utf8)) else { return nil }
    defer { buffer.removeSubrange(buffer.startIndex..<end.upperBound) }
    return String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self)
  }

  private func give(_ most: Int) -> Int {
    let piece = Data(buffer.prefix(most))
    buffer.removeFirst(piece.count)
    if !piece.isEmpty { client?.urlProtocol(self, didLoad: piece) }
    return piece.count
  }

  private func read() {
    while !over {
      switch state {
      case .head:
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
          if buffer.count > 256 * 1024 { fail(.badServerResponse) }
          return
        }
        let text = String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self)
        buffer.removeSubrange(buffer.startIndex..<end.upperBound)
        if !head(text.components(separatedBy: "\r\n")) { return }
      case .none, .length(0): return finish()
      case .length(let left):
        if buffer.isEmpty { return }
        state = .length(left - give(left))
      case .chunkSize:
        guard let text = line() else { return }
        guard let size = Int(text.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces), radix: 16), size >= 0 else { return fail(.badServerResponse) }
        state = size == 0 ? .trailer : .chunk(size)
      case .chunk(0): state = .chunkEnd
      case .chunk(let left):
        if buffer.isEmpty { return }
        state = .chunk(left - give(left))
      case .chunkEnd:
        guard line() != nil else { return }
        state = .chunkSize
      case .trailer:
        guard let text = line() else { return }
        if text.isEmpty { return finish() }
      case .untilClose:
        if buffer.isEmpty { return }
        _ = give(buffer.count)
      }
    }
  }

  private func head(_ lines: [String]) -> Bool {
    let first = lines[0].split(separator: " ", maxSplits: 2)
    guard first.count >= 2, first[0].hasPrefix("HTTP/1."), let code = Int(first[1]), let url = request.url else {
      fail(.badServerResponse)
      return false
    }
    if (100..<200).contains(code) { return true }
    var headers: [String: String] = [:]
    for text in lines.dropFirst() {
      guard let colon = text.firstIndex(of: ":") else { continue }
      let name = String(text[..<colon]), value = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      headers[name] = headers[name].map { $0 + ", " + value } ?? value
    }
    guard let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: headers) else {
      fail(.badServerResponse)
      return false
    }
    if [301, 302, 303, 307, 308].contains(code), let to = response.value(forHTTPHeaderField: "Location"), let next = URL(string: to, relativeTo: url) {
      var redirected = request
      redirected.url = next.absoluteURL
      if code == 303 || (code < 303 && request.httpMethod == "POST") { redirected.httpMethod = "GET"; redirected.httpBody = nil; redirected.httpBodyStream = nil }
      over = true
      connection?.cancel()
      client?.urlProtocol(self, wasRedirectedTo: redirected, redirectResponse: response)
      return false
    }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    if request.httpMethod == "HEAD" || code == 204 || code == 304 {
      state = .none
    } else if response.value(forHTTPHeaderField: "Transfer-Encoding")?.lowercased().contains("chunked") == true {
      state = .chunkSize
    } else if let length = response.value(forHTTPHeaderField: "Content-Length") {
      guard let length = Int(length), length >= 0 else { fail(.badServerResponse); return false }
      state = .length(length)
    } else {
      state = .untilClose
    }
    return true
  }
}
