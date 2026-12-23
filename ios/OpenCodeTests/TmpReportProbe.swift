import ComposableArchitecture
import Foundation
import Testing
@testable import OpenCode

/// Temporary: which way of sending a report ends the app. Each way is its own test, so each crash is its own.
@MainActor
@Suite(.serialized)
struct TmpReportProbe {
  nonisolated static let report = ReplyReport(reason: .hate, reply: "A rude reply.", model: "m", note: "n")
  nonisolated static let client = RhobearAccountClient { request in
    (Data(#"{"reference":"R"}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!)
  }

  @Test func a1_plainTask() async throws {
    let client = Self.client
    #expect(try await Task { try await client.report(Self.report) }.value == "R")
  }
  @Test func a2_typedClosure() async throws {
    let client = Self.client
    #expect(try await Task { () async throws -> String in try await client.report(Self.report) }.value == "R")
  }
  @Test func a3_result() async throws {
    let client = Self.client
    let result = await Task { () async -> String? in try? await client.report(Self.report) }.value
    #expect(result == "R")
  }
  @Test func b1_detachedPlainTask() async throws {
    let client = Self.client
    let value = await Task.detached { () async -> String? in
      do { return try await Task { try await client.report(Self.report) }.value } catch { return nil }
    }.value
    #expect(value == "R")
  }
  @Test func b2_detachedDirect() async throws {
    let client = Self.client
    let value = await Task.detached { () async -> String? in try? await client.report(Self.report) }.value
    #expect(value == "R")
  }
  @Test func c1_descriptionOffMain() async {
    let text = await Task.detached { Self.report.description }.value
    #expect(text.contains("rude"))
  }
  @Test func d1_reducer() async {
    var state = ReplyReportFeature.State(id: "m", reply: "A rude reply.", model: nil)
    state.reason = .hate
    let store = TestStore(initialState: state) { ReplyReportFeature() } withDependencies: { $0.rhobearAccount = Self.client }
    store.exhaustivity = .off
    await store.send(.sendTapped)
    await store.receive(\.sent)
  }
}
