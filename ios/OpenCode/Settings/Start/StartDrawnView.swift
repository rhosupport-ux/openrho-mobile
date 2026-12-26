import ComposableArchitecture
import SwiftUI

/// The first start as drawn for 1.2: what you do, how you start, what it may use, and where the
/// work happens. The app's own sign-in, pairing and look-around follow the choice.
struct StartDrawnView: View {
  let store: StoreOf<StartFeature>
  let catalog: StartCatalog?

  var body: some View {
    VStack(spacing: 0) {
      header
      ScrollView {
        VStack(alignment: .leading, spacing: 18) {
          VStack(alignment: .leading, spacing: 8) {
            Text(title)
              .font(.largeTitle.weight(.bold))
              .foregroundStyle(ThemePalette.strongText)
              .accessibilityAddTraits(.isHeader)
            Text(lead)
              .foregroundStyle(ThemePalette.secondaryText)
          }
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 20)
          RhoOrbAtWork(.thinking, size: 120, showsWord: false, ink: ThemePalette.text, ball: ThemePalette.orb)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
          step
        }
        .padding(.vertical, 8)
      }
      footer
    }
  }

  private var number: Int {
    switch store.page {
    case .show: 0
    case .choose: 1
    case .may: 2
    default: 3
    }
  }

  private var title: String { ["What do you do?", "How do you start?", "What may it use?", "Say it here. It happens there."][number] }

  private var lead: String {
    ["Swipe to the one that fits.", "You can do the other one later.", "The phone asks you once more for each.", "Your phone asks, your computer does the work."][number]
  }

  private var header: some View {
    HStack(spacing: 8) {
      BarSign(name: "s-openrho", size: 24)
      Text("OpenRho").font(.headline)
      HStack(spacing: 8) {
        ForEach(0..<4) { bead in
          Circle()
            .fill(bead == number ? ThemePalette.orb : ThemePalette.secondaryText.opacity(bead < number ? 0.9 : 0.35))
            .frame(width: bead == number ? 11 : 7, height: bead == number ? 11 : 7)
        }
      }
      .padding(.leading, 4)
      .accessibilityElement()
      .accessibilityLabel("Step \(number + 1) of 4")
      Spacer()
      if store.page != .choose {
        Button("Skip") { store.send(.skipTapped) }
          .foregroundStyle(ThemePalette.secondaryText)
          .frame(minWidth: 44, minHeight: 44)
      }
    }
    .foregroundStyle(ThemePalette.strongText)
    .padding(.horizontal, 20)
    .frame(minHeight: 48)
  }

  @ViewBuilder private var step: some View {
    switch store.page {
    case .show: jobs
    case .choose: ways
    case .may: permissions
    default: example
    }
  }

  // MARK: What do you do

  private var jobs: some View {
    ScrollView(.horizontal) {
      HStack(alignment: .top, spacing: 12) {
        ForEach(catalog?.jobs ?? []) { job in
          let isChosen = store.answers.job == job.id
          Button { store.send(.jobPicked(job.id)) } label: {
            VStack(spacing: 10) {
              BarSign(name: job.id == "games" ? "f-gamer" : "f-\(job.id)", size: 68)
                .foregroundStyle(ThemePalette.strongText)
              Text(job.name)
                .font(.title3.weight(.bold))
                .foregroundStyle(ThemePalette.strongText)
              Text("Try: “\(Self.firstJob(job.id))”")
                .font(.footnote)
                .foregroundStyle(ThemePalette.secondaryText)
                .multilineTextAlignment(.center)
            }
            .padding(16)
            .frame(width: 200)
            .frame(minHeight: 190)
            .modifier(StartChoice(isChosen: isChosen))
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(isChosen ? .isSelected : [])
        }
      }
      .padding(.horizontal, 20)
    }
    .scrollIndicators(.hidden)
  }

  static func firstJob(_ job: String?) -> String {
    switch job {
    case "student": "Read my notes and ask me ten questions."
    case "developer": "Tell me in five lines what this project does."
    case "business": "List who has not paid yet."
    case "creator": "Find my ten best photos, and say why."
    case "teacher": "Make a one-page exercise from my text."
    case "maker": "Make a small box for two AA batteries."
    case "designer": "Write down the colors of these pictures."
    case "games": "Make a tiny game I can play right now."
    default: "Look through my Downloads and tell me what can go."
    }
  }

  // MARK: How do you start

  private var ways: some View {
    VStack(spacing: 10) {
      way(.signIn, sign: "f-signin", "Sign in", "Apple, Google, GitHub or your mail. It finds your computer by itself.")
      way(.connect, sign: "f-computer", "Connect my computer", "OpenRho runs there already. Point the camera at its code.")
      way(.look, sign: "s-vision", "Just look around", "No account. You see what it can do.")
    }
    .padding(.horizontal, 20)
  }

  private func way(_ way: StartFeature.Way, sign: String, _ name: String, _ note: String) -> some View {
    let isChosen = store.way == way
    return Button { store.send(.wayPicked(way)) } label: {
      HStack(spacing: 14) {
        BarSign(name: sign, size: 40)
        VStack(alignment: .leading, spacing: 3) {
          Text(name).font(.headline)
          Text(note).font(.footnote).foregroundStyle(ThemePalette.secondaryText)
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      .foregroundStyle(ThemePalette.strongText)
      .padding(16)
      .modifier(StartChoice(isChosen: isChosen))
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(isChosen ? .isSelected : [])
  }

  // MARK: What may it use

  private var permissions: some View {
    VStack(alignment: .leading, spacing: 12) {
      VStack(spacing: 14) {
        permission(.tell, sign: "f-bell", "Tell you", "When a job is done, or needs a yes from you")
        permission(.hear, sign: "s-voice", "Hear you", "So you can talk instead of typing")
        permission(.see, sign: "s-vision", "See", "For the code on your computer, and pictures you send")
      }
      .padding(16)
      .modifier(StartChoice(isChosen: false))
      Text("Leave them all off if you like. Rho still works, it only waits quietly.")
        .font(.subheadline)
        .foregroundStyle(ThemePalette.secondaryText)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal, 20)
  }

  private func permission(_ permission: StartPermission, sign: String, _ name: String, _ note: String) -> some View {
    Toggle(isOn: Binding(
      get: { store.allowed.contains(permission) },
      set: { if $0 { store.send(.permissionTapped(permission)) } }
    )) {
      HStack(spacing: 12) {
        BarSign(name: sign, size: 28)
        VStack(alignment: .leading, spacing: 2) {
          Text(name).font(.subheadline.weight(.semibold))
          Text(note).font(.footnote).foregroundStyle(ThemePalette.secondaryText)
        }
      }
      .foregroundStyle(ThemePalette.strongText)
    }
    .tint(ThemePalette.orb)
  }

  // MARK: Where the work happens

  private var example: some View {
    VStack(spacing: 18) {
      HStack(spacing: 18) {
        Image(systemName: "iphone").font(.system(size: 64, weight: .light))
        Image(systemName: "ellipsis").font(.system(size: 28))
        Image(systemName: "laptopcomputer").font(.system(size: 76, weight: .light))
      }
      .foregroundStyle(ThemePalette.strongText)
      .accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 6) {
        Text("For example").font(.footnote.weight(.semibold)).foregroundStyle(ThemePalette.secondaryText)
        Text(Self.firstJob(store.answers.job)).foregroundStyle(ThemePalette.strongText)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(16)
      .modifier(StartChoice(isChosen: false))
    }
    .padding(.horizontal, 20)
  }

  private var footer: some View {
    HStack(spacing: 16) {
      if store.page != .show {
        Button("Back") { store.send(.back) }
          .foregroundStyle(ThemePalette.secondaryText)
          .frame(minWidth: 44, minHeight: 48)
      }
      Button { store.send(.next) } label: {
        Text(store.page == .say ? "Start" : "Next")
          .font(.headline)
          .frame(maxWidth: .infinity, minHeight: 52)
      }
      .buttonStyle(HouseButtonStyle(shape: Capsule()))
    }
    .padding(.horizontal, 20)
    .padding(.vertical, 12)
  }
}

/// A card to pick: light until it is the chosen one, then black with a silver edge.
private struct StartChoice: ViewModifier {
  let isChosen: Bool
  @Environment(\.colorScheme) private var colorScheme

  func body(content: Content) -> some View {
    content
      // On black the card's words and signs take their night colours.
      .environment(\.colorScheme, isChosen ? .dark : colorScheme)
      .background(isChosen ? HouseInk.ground(colorScheme) : ThemePalette.canvas, in: .rect(cornerRadius: 20))
      .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(isChosen ? HouseInk.silver : ThemePalette.border, lineWidth: isChosen ? 1.5 : 0.5))
      .contentShape(.rect(cornerRadius: 20))
  }
}
