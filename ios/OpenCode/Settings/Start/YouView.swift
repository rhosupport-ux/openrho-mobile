import ComposableArchitecture
import SwiftUI

/// Who is signed in, as You shows it.
struct StartPerson: Equatable {
  var name: String
  var signedInWith: String?
  var isLeaving = false
  /// What is left of the credit, or that it couldn't be read; nil until the cloud has said.
  var credit: String?
}

/// You: the account, what the AI knows about the person, their computers and their plan.
struct YouView: View {
  let store: StoreOf<StartFeature>
  let catalog: StartCatalog?
  let person: StartPerson?
  let computers: Int
  let plan: StoreOf<PlanFeature>

  var body: some View {
    ScrollView {
      VStack(spacing: 12) {
        if store.isAboutOpen {
          if let catalog { about(catalog) }
        } else {
          account
          StartRow(
            title: "About you", note: "What you do, how you want to see it, what to connect",
            action: { store.send(.aboutTapped(true)) }
          ) {
            StartPicture(file: catalog?.jobs.first { $0.id == store.answers.job }?.icon ?? catalog?.icons["cub"])
              .frame(width: 40, height: 40)
          }
          StartRow(title: "My Servers", note: connected, action: { store.send(.asked(.computers)) }) {
            StartPicture(file: catalog?.icons["machines"]).frame(width: 40, height: 40)
          }
          if computers > 0 {
            StartRow(title: "Settings", note: "Look, language, keys, models and voice", action: { store.send(.asked(.settings)) }) {
              StartPicture(file: catalog?.icons["settings"]).frame(width: 40, height: 40)
            }
          }
          if person != nil { YourPlan(store: plan, icon: catalog?.icons["core"]) }
        }
      }
      .padding(.horizontal, 20)
      .padding(.vertical, 12)
      .frame(maxWidth: 560)
      .frame(maxWidth: .infinity)
    }
    .id(store.isAboutOpen)
    .background(ThemePalette.canvas)
    .screenName(store.isAboutOpen ? "About You" : "You")
  }

  private var connected: String {
    switch computers {
    case 0: "None connected yet"
    case 1: "One connected"
    default: "\(computers) connected"
    }
  }

  @ViewBuilder private var account: some View {
    HStack {
      Text("You")
        .font(.title.weight(.bold))
        .foregroundStyle(ThemePalette.strongText)
        .accessibilityAddTraits(.isHeader)
      Spacer(minLength: 0)
      AppearanceModeMenu { store.send(.modePicked($0)) }
        .foregroundStyle(ThemePalette.secondaryText)
    }
    HStack(spacing: 12) {
      if let person { StartLetter(letter: person.name.prefix(1).uppercased(), size: 40) }
      VStack(alignment: .leading, spacing: 2) {
        Text(person?.name ?? "Signed out")
          .font(.headline)
          .foregroundStyle(ThemePalette.text)
        if let note {
          Text(note)
            .font(.footnote)
            .foregroundStyle(ThemePalette.secondaryText)
        }
        if let credit = person?.credit {
          Text(credit)
            .font(.footnote)
            .foregroundStyle(ThemePalette.secondaryText)
            .accessibilityIdentifier("you-credit")
        }
      }
      .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
      Button(person == nil ? "Sign in" : "Sign out") { store.send(.asked(person == nil ? .signIn : .signOut)) }
        .openCodeSecondaryButton()
        .controlSize(.regular)
        .disabled(person?.isLeaving == true)
    }
    .padding(14)
    .startCard()
  }

  private var note: String? {
    guard let person else { return "Your chats stay on your computer." }
    return person.signedInWith.map { "Signed in with \($0)" }
  }

  /// The first start's three answers, to change any time.
  @ViewBuilder private func about(_ catalog: StartCatalog) -> some View {
    StartBack { store.send(.aboutTapped(false)) }
      .frame(maxWidth: .infinity, alignment: .leading)
    StartTitle("What do you do?")
    StartJobs(store: store, catalog: catalog)
    StartTitle("How do you want to see it?")
      .padding(.top, 16)
    view("builder", "Builder", "Show me the code and commands.")
    view("results", "Results", "Show me progress and what got done.")
    StartTitle("Give it hands.")
      .padding(.top, 16)
    StartHands(store: store, catalog: catalog)
  }

  private func view(_ id: String, _ title: String, _ note: String) -> some View {
    StartRow(title: title, note: note, isChosen: store.answers.view == id, action: { store.send(.viewPicked(id)) }) { EmptyView() }
  }
}
