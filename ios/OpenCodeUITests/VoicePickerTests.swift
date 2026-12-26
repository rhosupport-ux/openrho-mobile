// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import XCTest

/// Settings → Voice → Voice against `scripts/session-lab.py`, then the
/// scripted lab call (`OPENCODE_LAB_VOICE_DEMO`), whose log names the voice.
/// The simulator plays no call audio: hearing the voice needs a phone.
@MainActor
final class VoicePickerTests: SessionLabUITestCase {
  override var launchEnvironment: [String: String] {
    var environment = super.launchEnvironment
    environment["OPENCODE_LAB_VOICE_DEMO"] = "1"
    environment["OPENCODE_LAB_VOICE_MUTE_OUTPUT"] = "1"
    return environment
  }

  private var voiceRow: XCUIElement { app.buttons["voice-picker-row"] }

  func testPickingAVoiceChecksItUpdatesTheRowAndReachesTheCallLog() async throws {
    try await start(
      mode: "markdown",
      // Voice on for this launch only (the argument domain), so the row shows.
      launchArguments: interfaceStyleArguments("dark") + ["-voice-mode-enabled", "<true/>"]
    )
    try await openVoicePage()

    // Pick Cedar: it's checked, Marin isn't, and the row reads Cedar.
    try await choose("cedar")
    let checked = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@ AND selected == YES", "call-voice-"))
    XCTAssertEqual(checked.count, 1, "Only the chosen voice is checked")
    tap(app.navigationBars["Voice"].buttons.firstMatch)
    XCTAssertTrue(voiceRow.waitForExistence(timeout: 5))
    try await waitUntil { "\(self.voiceRow.label) \(self.voiceRow.value ?? "")".contains("Cedar") }
    try await Task.sleep(for: .milliseconds(900))
    capture("voice-row-cedar")

    // The next call starts with it, and its log says so.
    try await closeSettings()
    startCallFromDrawer()
    XCTAssertTrue(callOrb.waitForExistence(timeout: 5))
    try await Task.sleep(for: .seconds(4))
    endVoiceCall()
    XCTAssertTrue(callOrb.waitForNonExistence(timeout: 10))
    try await openDrawer()
    tap(app.buttons["Settings"])
    XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    tap(app.buttons["settings-voice"])
    XCTAssertTrue(app.navigationBars["Voice"].waitForExistence(timeout: 5))
    let history = app.buttons["diagnostics-history"]
    for _ in 0..<3 where !history.isHittable { app.swipeUp() }
    tap(history)
    let newest = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "voice-call-log-")).firstMatch
    tap(newest)
    tap(app.buttons["Play"])
    let note = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Voice: cedar")).firstMatch
    XCTAssertTrue(note.waitForExistence(timeout: 5), "The call log names the voice")
    try await Task.sleep(for: .milliseconds(1200))
    capture("call-log-voice-cedar")

    // Back to the default, so later runs start from Marin.
    tap(app.navigationBars["Session rendering lab"].buttons.firstMatch)
    tap(app.navigationBars["History"].buttons.firstMatch)
    XCTAssertTrue(app.navigationBars["Voice"].waitForExistence(timeout: 5))
    tap(app.buttons["voice-part-speaks"])
    try await choose("marin")
  }

  /// The call's gear opens Voice itself; a voice picked there waits for the
  /// next call and says so; Restart call uses it; one Back is back at the call.
  func testTheCallsGearChangesTheVoiceAndRestartsTheCall() async throws {
    try await start(
      mode: "markdown",
      launchArguments: interfaceStyleArguments("dark") + ["-voice-mode-enabled", "<true/>"]
    )
    startCallFromDrawer()
    XCTAssertTrue(callOrb.waitForExistence(timeout: 5))
    try await Task.sleep(for: .seconds(4))
    tap(callOrb)
    let gear = app.buttons["floating-call-settings"]
    XCTAssertTrue(gear.waitForExistence(timeout: 5))
    try await Task.sleep(for: .milliseconds(900))
    capture("call-settings-1-card")
    tap(gear)
    XCTAssertTrue(app.navigationBars["Voice"].waitForExistence(timeout: 5))
    XCTAssertTrue(callOrb.waitForExistence(timeout: 5), "The call goes on as the orb")
    let restart = app.buttons["voice-restart-call"]
    XCTAssertFalse(restart.exists, "Nothing waits before a change")
    tap(app.buttons["voice-part-speaks"])
    try await Task.sleep(for: .milliseconds(900))
    capture("call-settings-2-voice")
    try await choose("cedar")
    XCTAssertTrue(restart.waitForExistence(timeout: 5), "The change waits for the next call")
    capture("call-settings-3-waits")
    tap(app.navigationBars["Voice"].buttons.firstMatch)
    XCTAssertTrue(voiceRow.waitForExistence(timeout: 5))
    XCTAssertTrue(restart.waitForExistence(timeout: 5))
    try await Task.sleep(for: .milliseconds(900))
    capture("call-settings-4-waits-on-the-page")
    tap(restart)
    XCTAssertTrue(restart.waitForNonExistence(timeout: 5), "The call runs on it now")
    XCTAssertTrue(callOrb.exists)
    try await Task.sleep(for: .seconds(4))
    capture("call-settings-5-restarted")
    tap(app.navigationBars["Voice"].buttons.firstMatch)
    XCTAssertTrue(app.buttons["End voice call"].waitForExistence(timeout: 5), "One Back is back at the call's card")
    try await Task.sleep(for: .milliseconds(900))
    capture("call-settings-6-back-at-the-call")
    endVoiceCall()
    XCTAssertTrue(callOrb.waitForNonExistence(timeout: 10))

    // Back to the default, so later runs start from Marin; with no call nothing waits.
    try await openVoicePage()
    try await choose("marin")
    XCTAssertFalse(restart.exists)
  }

  private func openVoicePage() async throws {
    try await openDrawer()
    tap(app.buttons["Settings"])
    XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    try await Task.sleep(for: .milliseconds(600))
    tap(app.buttons["settings-voice"])
    let speaks = app.buttons["voice-part-speaks"]
    XCTAssertTrue(speaks.waitForExistence(timeout: 5))
    tap(speaks)
    XCTAssertTrue(voiceRow.waitForExistence(timeout: 5))
    try await Task.sleep(for: .milliseconds(700))
  }

  private func choose(_ voice: String) async throws {
    tap(voiceRow)
    let option = app.buttons["call-voice-\(voice)"]
    let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "call-voice-"))
    XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
    // The list is lazy: rows below the sheet's fold appear as it scrolls.
    for _ in 0..<8 where !(option.exists && option.isHittable) {
      rows.element(boundBy: rows.count / 2).swipeUp(velocity: .slow)
    }
    try await Task.sleep(for: .milliseconds(700))
    tap(option)
    try await waitUntil { option.isSelected }
    try await Task.sleep(for: .milliseconds(700))
    capture("voice-list-\(voice)")
  }

  private func closeSettings() async throws {
    tap(app.navigationBars["Voice"].buttons.firstMatch)
    XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
    tap(settingsBackButton)
    try await waitUntil { !self.app.navigationBars["Settings"].exists }
    let session = app.buttons.matching(NSPredicate(
      format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "drawer-session-row-", "Session rendering lab"
    )).firstMatch
    if session.exists, session.isHittable { tap(session) }
    XCTAssertTrue(app.buttons["Dictate message"].waitForExistence(timeout: 10))
  }
}
