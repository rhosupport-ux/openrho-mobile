import ComposableArchitecture
import SwiftUI

/// Settings › Skills: what this computer offers, each with a switch. Nothing
/// is added or removed here.
struct SkillsView: View {
  @State private var store: StoreOf<ServerCapabilitiesFeature>

  init(server: OpenCodeServer) {
    _store = State(initialValue: Store(initialState: ServerCapabilitiesFeature.State(server: server, page: .skills)) {
      ServerCapabilitiesFeature()
    })
  }

  var body: some View {
    List {
      content
    }
    .overlay { stateView }
    .listSectionSpacing(.compact)
    .navigationTitle("Skills")
    .screenName("Settings › Skills")
    .navigationBarTitleDisplayMode(.inline)
    .task { store.send(.task) }
    .onDisappear { store.send(.disappeared) }
    .refreshable { await store.send(.refreshPulled).finish() }
    .capabilitiesDoor(store)
    .capabilitiesReturnRefresh(store)
    .accessibilityIdentifier("settings-skills")
  }

  @ViewBuilder
  private var content: some View {
    if store.needsDoor {
      Section {
        Button { store.send(.doorTapped) } label: {
          Label(KeyDoorWords.letIn, systemImage: "key.fill")
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("skills-door")
      } footer: {
        Text(KeyDoorWords.unknownPhoneDescription(store.server.friendlyName))
      }
    } else if let skills = store.capabilities?.skills {
      if skills.isEmpty {
        Section {
          Text("No skills on \(store.server.friendlyName) yet. Add them there in OpenRho.")
            .foregroundStyle(.secondary)
        } footer: {
          if let error = store.skillError {
            Text(error).foregroundStyle(.red)
          } else if let problem = store.loadProblem {
            Text(problem.sentence).foregroundStyle(.red)
            Button("Try Again") { store.send(.refreshPulled) }
          }
        }
      } else {
        Section {
          ForEach(skills) { skill in
            SkillRow(
              skill: skill,
              isOn: store.state.skillIsOn(skill),
              isChanging: store.changingSkills.contains(skill.id)
            ) { on in
              store.send(.skillToggled(id: skill.id, on: on))
            }
          }
        } footer: {
          if let error = store.skillError {
            Text(error).foregroundStyle(.red)
          } else if let problem = store.loadProblem {
            Text(problem.sentence).foregroundStyle(.red)
            Button("Try Again") { store.send(.refreshPulled) }
          }
        }
      }
    }
  }

  @ViewBuilder
  private var stateView: some View {
    if store.needsDoor {
      EmptyView()
    } else if store.capabilities == nil {
      if let problem = store.loadProblem {
        switch problem {
        case let .unreachable(name):
          ContentUnavailableView {
            Label("Couldn’t Reach \(name)", systemImage: "wifi.exclamationmark")
          } description: {
            Text("Check that it’s on and OpenRho is open.")
          } actions: {
            Button("Try Again") { store.send(.refreshPulled) }
              .openCodeSecondaryButton()
          }
        case .tooOld:
          ContentUnavailableView {
            Label("Update OpenRho on \(store.server.friendlyName)", systemImage: "desktopcomputer")
          } description: {
            Text("Its version doesn’t have this list yet.")
          } actions: {
            Button("Try Again") { store.send(.refreshPulled) }
              .openCodeSecondaryButton()
          }
        case let .other(message):
          ContentUnavailableView {
            Label("Couldn’t Load Skills", systemImage: "exclamationmark.triangle")
          } description: {
            Text(message)
          } actions: {
            Button("Try Again") { store.send(.refreshPulled) }
              .openCodeSecondaryButton()
          }
        }
      } else if let error = store.error {
        ContentUnavailableView {
          Label("Couldn’t Load Skills", systemImage: "exclamationmark.triangle")
        } description: {
          Text(error)
        } actions: {
          Button("Try Again") { store.send(.refreshPulled) }
            .openCodeSecondaryButton()
        }
      } else {
        ProgressView("Loading Skills")
      }
    }
  }
}

private struct SkillRow: View {
  let skill: OpenCodeAutocompleteSkill
  let isOn: Bool
  let isChanging: Bool
  let onToggle: (Bool) -> Void

  var body: some View {
    if skill.on == nil {
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        label
        Spacer(minLength: 0)
        Text("On")
          .foregroundStyle(.secondary)
      }
      .accessibilityElement(children: .combine)
    } else {
      Toggle(isOn: Binding(get: { isOn }, set: onToggle)) {
        label
      }
      .disabled(isChanging)
    }
  }

  private var label: some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(skill.name)
      if let description = skill.description, !description.isEmpty {
        Text(description)
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .lineLimit(2)
      }
    }
  }
}
