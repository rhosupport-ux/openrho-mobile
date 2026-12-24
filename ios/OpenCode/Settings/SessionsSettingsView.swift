// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import Sharing
import SwiftUI

/// Settings › Sessions › Session List: Group By, Open Sessions, and which
/// computers' chats the drawer shows. The experiment, or a second saved
/// computer, puts it up.
private struct SessionListSettingsSection: View {
  var send: (HomeFeature.SettingsAction) -> Void
  @Shared(.experimental(.sessionList)) private var sessionListSwitch
  @Shared(.savedServers) private var savedServers: [OpenCodeServer]
  @Shared(.savedServer) private var savedServer: OpenCodeServer?
  @Shared(.sessionListGrouping) private var grouping: SessionListGrouping
  @Shared(.sessionListShowsOpen) private var showsOpen: Bool
  @Shared(.sessionListHiddenServerIDs) private var hiddenServerIDs: Set<String>
  @State private var showsAllServers = false

  var body: some View {
    if sessionListOptionsOn(experimentOn: experimentOn, savedServers: savedServers.count) {
      Section {
        Picker("Group By", selection: Binding(
          get: { grouping.shown(savedServers: savedServers.count) }, set: { send(.sessionListGroupingChanged($0)) }
        )) {
          ForEach(sessionListGroupingOptions(savedServers: savedServers.count), id: \.self) { option in
            Text(option.title).tag(option)
          }
        }
        .accessibilityIdentifier("settings-session-list-grouping")
        if experimentOn {
          Toggle("Open Sessions", isOn: Binding(get: { showsOpen }, set: { send(.sessionListShowsOpenChanged($0)) }))
            .accessibilityIdentifier("settings-session-list-open")
        }
      } header: {
        Text("Session List")
      } footer: {
        if experimentOn { Text("Chats you open wait in Open until you close them.") }
      }
      if savedServers.count > 1 {
        Section {
          ForEach(visibleServers, id: \.persistenceID) { server in
            Toggle(server.friendlyName, isOn: Binding(
              get: { server.persistenceID == savedServer?.persistenceID || !hiddenServerIDs.contains(server.persistenceID) },
              set: { send(.sessionListServerShownChanged(server.persistenceID, $0)) }
            ))
            .disabled(server.persistenceID == savedServer?.persistenceID)
          }
          if visibleServers.count < savedServers.count {
            Button("Show All \(savedServers.count) Computers") { showsAllServers = true }
          }
        } header: {
          Text("Show Chats From")
        } footer: {
          Text("The computer in use always shows.")
        }
      }
    }
  }

  private var experimentOn: Bool { ExperimentalFeature.sessionList.isActive(sessionListSwitch) }

  private var visibleServers: [OpenCodeServer] {
    showsAllServers ? savedServers : Array(savedServers.prefix(5))
  }
}

/// Settings › Sessions: Open at Launch, New Chats (where they start), Thinking and
/// Composer (Return Key Sends and the default agent), and Sound Effects.
struct SessionsSettingsView: View {
  /// The folder the connected server was started in, once it has said.
  var defaultDirectory: String?
  /// This server's Open at Launch, and its chosen session's title.
  var openAtLaunch: OpenAtLaunch = OpenAtLaunch.defaultBase.choice
  var openAtLaunchTitle: String?
  var send: (HomeFeature.SettingsAction) -> Void = { _ in }
  @Shared(.returnKeySends) private var returnKeySends = false
  @Shared(.sendVoiceAsAudio) private var sendVoiceAsAudio = false
  @Shared(.thinkingView) private var thinkingView = .folded
  @Shared(.newSessionStart) private var newSessionStart = .defaultDirectory

  var body: some View {
    List {
      Section {
        Picker("Open at Launch", selection: Binding(get: { openAtLaunch }, set: { send(.openAtLaunchChanged($0)) })) {
          Text("New Chat").tag(OpenAtLaunch.newSession)
          Text("Last Session").tag(OpenAtLaunch.lastSession)
          if openAtLaunch.sessionID != nil {
            Text(openAtLaunchTitle ?? "Session").tag(openAtLaunch)
          }
        }
        .accessibilityIdentifier("settings-open-at-launch")
      } footer: {
        Text("What the app shows when you open it, or come back after an hour away.")
      }
      Section {
        Picker("Start In", selection: Binding(get: { newSessionStart }, set: { send(.newSessionStartChanged($0)) })) {
          ForEach(NewSessionStart.allCases) { Text($0.title).tag($0) }
        }
        .accessibilityIdentifier("settings-new-session-start")
      } header: {
        Text("New Chats")
      } footer: {
        Text(startFooter)
      }
      Section {
        Picker("Thinking", selection: Binding(get: { thinkingView }, set: { send(.thinkingViewChanged($0)) })) {
          ForEach(ThinkingView.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .accessibilityIdentifier("settings-thinking")
      } footer: {
        Text("What a model thinks before it answers. Folded shows its newest lines while it thinks, then how long it took; tap to read it.")
      }
      Section {
        Toggle("Return Key Sends", isOn: Binding(get: { returnKeySends }, set: { send(.returnKeySendsChanged($0)) }))
          .accessibilityIdentifier("settings-return-key-sends")
      } header: {
        Text("Composer")
      } footer: {
        Text("⌘↩\u{FE0E} always sends.")
      }
      Section {
        Toggle("Send Voice as Audio", isOn: Binding(get: { sendVoiceAsAudio }, set: { send(.sendVoiceAsAudioChanged($0)) }))
          .accessibilityIdentifier("settings-send-voice-as-audio")
      } footer: {
        Text("Compatible models hear your recording. Stop before sending to edit the text instead.")
      }
      DefaultAgentSection { send(.defaultAgentChanged($0)) }
      SessionListSettingsSection(send: send)
      SoundEffectsSection(send: send)
    }
    .listSectionSpacing(.compact)
    .navigationTitle("Sessions")
    .screenName("Settings › Sessions")
    .navigationBarTitleDisplayMode(.inline)
  }

  private var startFooter: String {
    switch (newSessionStart, defaultDirectory) {
    case let (.defaultDirectory, directory?): "New sessions start in \(directory), where the server was started."
    case (.defaultDirectory, nil): "New sessions start in the folder the server was started in."
    case (.recentProject, _): "New sessions start in the project you used most recently."
    }
  }
}
