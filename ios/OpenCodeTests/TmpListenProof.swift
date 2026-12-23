import AVFoundation
import ComposableArchitecture
import SwiftUI
import Testing
import UIKit
@testable import OpenCode

/// Temporary, never merged: how long the old way stayed silent on a long reply, and the new way's first sound; the Listen row, photographed.
@MainActor
@Suite(.serialized)
struct TmpListenProof {
  final class Done: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    let finished = LockIsolated(false)
    func speechSynthesizer(_: AVSpeechSynthesizer, didFinish _: AVSpeechUtterance) { finished.setValue(true) }
  }

  @Test func theOldWayRendersEverythingFirst() async throws {
    let text = ListenSpeechAdapterTests.longReply
    let synthesizer = AVSpeechSynthesizer(), done = Done(), frames = LockIsolated(0), ended = LockIsolated(false)
    synthesizer.delegate = done
    let began = ContinuousClock.now
    synthesizer.write(AVSpeechUtterance(string: text)) { buffer in
      let count = Int((buffer as? AVAudioPCMBuffer)?.frameLength ?? 0)
      frames.withValue { $0 += count }
      if count == 0 { ended.setValue(true) }
    }
    while !done.finished.value, ContinuousClock.now - began < .seconds(180) { try await Task.sleep(for: .milliseconds(100)) }
    print("LISTEN-OLD category=\(AVAudioSession.sharedInstance().category.rawValue) characters=\(text.count) didFinish=\(done.finished.value) emptyBuffer=\(ended.value) after=\((ContinuousClock.now - began).description) frames=\(frames.value)")
  }

  @Test func theNewWayStartsAtOnce() async throws {
    let controller = ListenController(speech: .liveValue)
    let began = ContinuousClock.now
    controller.toggle(entryID: "m", text: ListenSpeechAdapterTests.longReply)
    while controller.phase(for: "m") == .loading { try await Task.sleep(for: .milliseconds(20)) }
    print("LISTEN-NEW phase=\(String(describing: controller.phase(for: "m"))) after=\((ContinuousClock.now - began).description) category=\(AVAudioSession.sharedInstance().category.rawValue) note=\(controller.note(for: "m") ?? "none")")
    controller.stop()
  }

  @Test func row() async throws {
    guard let folder = ProcessInfo.processInfo.environment["STORE_SHOTS"] else { return }
    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
    let scene = try #require(UIApplication.shared.connectedScenes.first as? UIWindowScene)
    for (name, wait, dark, large) in [("getting", 2.0, false, false), ("nosound", 11.0, false, false), ("nosound-dark", 11.0, true, false), ("nosound-large", 11.0, false, true)] {
      let controller = ListenController(speech: SpeechClient(read: { _, _ in
        SpeechClient.Reading(events: AsyncThrowingStream { _ in }, pause: {}, resume: {})
      }))
      let window = UIWindow(windowScene: scene)
      let row = ReplyActions(blocks: [.init(id: 0, kind: .paragraph("Own the miss."))], entryID: "m")
      window.rootViewController = UIHostingController(rootView: row.environment(\.listenController, controller).dynamicTypeSize(large ? .accessibility1 : .large))
      window.overrideUserInterfaceStyle = dark ? .dark : .light
      window.makeKeyAndVisible()
      controller.toggle(entryID: "m", text: "Own the miss.")
      try await Task.sleep(for: .seconds(wait))
      let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
      try image.pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent("listen-\(name).png"))
      window.isHidden = true
    }
  }
}
