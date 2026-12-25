import ComposableArchitecture
import SwiftUI

/// One of our own tools, as Look Around's chips and pages name it.
private struct StartShelf: Identifiable {
  let id, icon, chip, name, line: String
  var by: String?

  static let all = [
    StartShelf(id: "imagine", icon: "imagine", chip: "Imagine", name: "Imagine", line: "Three pictures for every ask.", by: "Examples we made earlier."),
    StartShelf(id: "voice", icon: "speech", chip: "Voice", name: "Voice", line: "Your words, read aloud."),
    StartShelf(
      id: "search", icon: "search", chip: "Search", name: "Search", line: "Your AI checks the live web before it answers.",
      by: "Real answers from our search, 23 December 2026."
    ),
    StartShelf(id: "vision", icon: "sight", chip: "Vision", name: "Vision", line: "Eyes for your AI.", by: "Vision’s own words. We made the pictures ourselves."),
    StartShelf(
      id: "3d", icon: "shaperho", chip: "3D", name: "ShapeRho", line: "Ask for a thing. Get a print file.",
      by: "Made earlier by our 3D engine. The editor runs on your computer or iPad."
    ),
    StartShelf(
      id: "servers", icon: "servers", chip: "Servers", name: "Servers", line: "A computer that stays on, so your AI keeps working when yours is off.",
      by: "A server you have shows up here, and you steer it from this \(ThisDevice.casualName)."
    ),
  ]
}

/// Look around: our tools, each with real results, and everything OpenRho works with. No price, nothing to buy.
struct LookAroundView: View {
  let store: StoreOf<StartFeature>
  let catalog: StartCatalog?
  let hasComputer: Bool

  var body: some View {
    VStack(spacing: 0) {
      if let catalog { content(catalog) }
    }
    .frame(maxWidth: 900)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .background(ThemePalette.canvas)
    .screenName("Look Around")
  }

  @ViewBuilder private func content(_ catalog: StartCatalog) -> some View {
    if let card = catalog.cards.first(where: { $0.id == store.openCard }) {
      StartBack { store.send(.cardTapped(nil)) }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 8)
      ScrollView {
        Group {
          if let shelf = StartShelf.all.first(where: { $0.id == card.page }) {
            StartShelfPage(shelf: shelf, store: store, catalog: catalog, hasComputer: hasComputer)
          } else {
            StartCardPage(card: card, hasComputer: hasComputer, store: store)
          }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 24)
      }
    } else {
      Text("Look around")
        .font(.title.weight(.bold))
        .foregroundStyle(ThemePalette.strongText)
        .accessibilityAddTraits(.isHeader)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
      ScrollView(.horizontal) {
        HStack(spacing: 8) {
          StartChip(name: "All", icon: nil, isChosen: store.shelf == nil) { store.send(.shelfPicked(nil)) }
          ForEach(StartShelf.all) { shelf in
            StartChip(name: shelf.chip, icon: catalog.icons[shelf.icon], isChosen: store.shelf == shelf.id) { store.send(.shelfPicked(shelf.id)) }
          }
        }
        .padding(.horizontal, 20)
      }
      .scrollIndicators(.hidden)
      if let shelf = StartShelf.all.first(where: { $0.id == store.shelf }) {
        ScrollView {
          StartShelfPage(shelf: shelf, store: store, catalog: catalog, hasComputer: hasComputer)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .id(shelf.id)
      } else {
        StartEverything(store: store, catalog: catalog)
      }
    }
  }
}

private struct StartChip: View {
  let name: String
  let icon: String?
  let isChosen: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      HStack(spacing: 8) {
        if let icon { StartPicture(file: icon).frame(width: 26, height: 26) }
        Text(name)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(isChosen ? ThemePalette.accent : ThemePalette.text)
      }
      .padding(.horizontal, 14)
      .frame(minHeight: 44)
      .background(isChosen ? AnyShapeStyle(ThemePalette.accent.opacity(0.12)) : AnyShapeStyle(ThemePalette.houseCard), in: .capsule)
      .openCodeTapTarget()
    }
    .openCodePressStyle()
    .accessibilityAddTraits(isChosen ? .isSelected : [])
  }
}

private struct StartEverything: View {
  private static let kinds: [(StartCatalog.Kind?, String)] = [
    (nil, "Everything"), (.ours, "Made by us"), (.models, "Models"), (.works, "Works with"), (.skills, "Skills"),
  ]

  let store: StoreOf<StartFeature>
  let catalog: StartCatalog

  var body: some View {
    HStack(spacing: 10) {
      Image(systemName: "magnifyingglass")
        .font(.subheadline)
        .foregroundStyle(ThemePalette.secondaryText)
        .accessibilityHidden(true)
      TextField("Find anything", text: Binding(get: { store.query }, set: { store.send(.queryChanged($0)) }))
        .font(.body)
        .submitLabel(.search)
        .autocorrectionDisabled()
    }
    .padding(.horizontal, 16)
    .frame(minHeight: 44)
    .background(ThemePalette.houseCard, in: .capsule)
    .padding(.horizontal, 20)
    .padding(.vertical, 10)
    ScrollView(.horizontal) {
      HStack(spacing: 0) {
        ForEach(Self.kinds, id: \.1) { kind, name in
          let isHere = kind == store.kind
          Button { store.send(.kindPicked(kind)) } label: {
            Text(name)
              .font(.subheadline.weight(isHere ? .semibold : .regular))
              .foregroundStyle(isHere ? ThemePalette.accent : ThemePalette.secondaryText)
              .padding(.horizontal, 8)
              .openCodeTapTarget()
          }
          .openCodePressStyle()
          .accessibilityAddTraits(isHere ? .isSelected : [])
        }
      }
      .padding(.horizontal, 12)
    }
    .scrollIndicators(.hidden)
    let cards = catalog.cards(of: store.kind, matching: store.query)
    if cards.isEmpty {
      StartNote("Nothing by that name. Try “voice” or “mail”.")
        .padding(24)
      Spacer(minLength: 0)
    } else if store.kind == nil, store.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      StartDeck(cards: cards) { store.send(.cardTapped($0)) }
    } else {
      ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
          ForEach(cards) { card in
            StartCatalogCard(card: card) { store.send(.cardTapped(card.id)) }
              .frame(height: 236)
          }
        }
        .padding(20)
      }
      .scrollDismissesKeyboard(.immediately)
    }
  }
}

/// The cards float past each other: the one in front is whole, its neighbours
/// stand behind it. Round and round: the last card stands beside the first.
private struct StartDeck: View {
  let cards: [StartCatalog.Card]
  let onOpen: (String) -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var front: Int?

  private static let turns = 40

  var body: some View {
    GeometryReader { room in
      let wide = min(248, room.size.width * 0.66)
      let tall = min(330, max(200, room.size.height - 24))
      ScrollView(.horizontal) {
        LazyHStack(spacing: 0) {
          ForEach(0..<(cards.count * Self.turns), id: \.self) { place in
            let card = cards[place % cards.count]
            StartCatalogCard(card: card, isSolid: true) { onOpen(card.id) }
              .frame(width: wide, height: tall)
              .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
              .scrollTransition(.interactive, axis: .horizontal) { [reduceMotion] shown, phase in
                shown
                  .scaleEffect(1 - 0.12 * abs(phase.value))
                  .offset(x: -phase.value * wide * 0.34)
                  .rotationEffect(.degrees(reduceMotion ? 0 : phase.value * 2))
              }
              .zIndex(-Double(abs(place - (front ?? middle))))
          }
        }
        .scrollTargetLayout()
        .frame(maxHeight: .infinity)
      }
      .scrollIndicators(.hidden)
      .scrollTargetBehavior(.viewAligned)
      .scrollPosition(id: $front, anchor: .center)
      .contentMargins(.horizontal, (room.size.width - wide) / 2, for: .scrollContent)
    }
    .onAppear { if front == nil { front = middle } }
  }

  private var middle: Int { cards.count * Self.turns / 2 }
}

private struct StartCatalogCard: View {
  let card: StartCatalog.Card
  var isSolid = false
  let onOpen: () -> Void

  var body: some View {
    Button(action: onOpen) {
      VStack(alignment: .leading, spacing: 0) {
        StartMark(card: card)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .clipped()
        VStack(alignment: .leading, spacing: 4) {
          HStack(spacing: 6) {
            if let badge = card.badge { StartPicture(file: badge).frame(width: 20, height: 20) }
            Text(card.name)
              .font(.headline)
              .foregroundStyle(ThemePalette.text)
              .lineLimit(1)
          }
          Text(card.line)
            .font(.footnote)
            .foregroundStyle(ThemePalette.secondaryText)
            .lineLimit(2...3)
          Text(card.note)
            .font(.footnote)
            .foregroundStyle(ThemePalette.accent)
            .lineLimit(1)
        }
        .multilineTextAlignment(.leading)
        .padding(14)
      }
      .startCard()
      .background(isSolid ? ThemePalette.canvas : .clear, in: .rect(cornerRadius: 18, style: .continuous))
      .openCodeTapTarget()
    }
    .openCodePressStyle()
    .accessibilityElement(children: .combine)
  }
}

private struct StartMark: View {
  let card: StartCatalog.Card

  var body: some View {
    if let photo = card.photo {
      StartPicture(file: photo, fills: true)
    } else if let icon = card.icon {
      StartPicture(file: icon).frame(width: 96, height: 96)
    } else {
      StartLetter(letter: card.initial, size: 64)
    }
  }
}

/// A card opened: what it does, and the one thing that really works from a phone: ask your own AI.
private struct StartCardPage: View {
  let card: StartCatalog.Card
  let hasComputer: Bool
  let store: StoreOf<StartFeature>

  var body: some View {
    VStack(spacing: 14) {
      if let photo = card.photo {
        StartPicture(file: photo, fills: true)
          .aspectRatio(1.3, contentMode: .fit)
          .clipShape(.rect(cornerRadius: 18, style: .continuous))
      } else if card.icon == nil {
        StartLetter(letter: card.initial, size: 64, ground: ThemePalette.houseCard)
      } else {
        StartMark(card: card)
      }
      StartTitle(card.name)
      StartLead(card.line)
      StartLead(how)
      StartUseIt(name: card.name, isModel: card.kind == .models, hasComputer: hasComputer, store: store)
    }
    .frame(maxWidth: 480)
    .frame(maxWidth: .infinity)
  }

  private var how: String {
    switch card.kind {
    case .ours: "Your AI uses it from your computer."
    case .models: "Pick it in any chat, with your own key or your plan."
    case .works: "Sign in to it once. Your AI asks before it sends, changes or deletes anything."
    case .skills: "Your AI learns this. It runs on your computer."
    }
  }
}

/// With a computer: a session that asks for it. Without one: the way to connect it.
private struct StartUseIt: View {
  let name: String
  let isModel: Bool
  let hasComputer: Bool
  let store: StoreOf<StartFeature>

  var body: some View {
    if !hasComputer {
      StartButton("Connect my computer") { store.send(.go(.connect)) }
    } else if isModel {
      StartButton("Pick it in a chat") { store.send(.tabPicked(.chat)) }
    } else {
      StartButton("Ask my AI to set it up") { store.send(.asked(.ask("Help me set up \(name) in OpenRho."))) }
    }
  }
}

/// One of our own tools: what somebody asked it, what really came out, and more examples a tap away.
private struct StartShelfPage: View {
  let shelf: StartShelf
  let store: StoreOf<StartFeature>
  let catalog: StartCatalog
  let hasComputer: Bool
  @Environment(\.openURL) private var openURL

  var body: some View {
    let samples = catalog.samples(of: shelf.id)
    let index = store.state.sampleIndex(shelf.id, in: catalog)
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        StartPicture(file: catalog.icons[shelf.icon]).frame(width: 52, height: 52)
        VStack(alignment: .leading, spacing: 2) {
          Text(shelf.name)
            .font(.title2.weight(.bold))
            .foregroundStyle(ThemePalette.strongText)
            .accessibilityAddTraits(.isHeader)
          Text(shelf.line)
            .font(.subheadline)
            .foregroundStyle(ThemePalette.secondaryText)
        }
        .fixedSize(horizontal: false, vertical: true)
      }
      if samples.count > 1 {
        ScrollView(.horizontal) {
          HStack(spacing: 8) {
            ForEach(Array(samples.enumerated()), id: \.element.id) { at, sample in
              StartChip(name: sample.name, icon: nil, isChosen: at == index) { store.send(.samplePicked(tool: shelf.id, index: at)) }
            }
          }
        }
        .scrollIndicators(.hidden)
      }
      if samples.indices.contains(index) { shown(samples[index]) }
      if shelf.id == "servers" { sizes }
      if let by = shelf.by { StartNote(by) }
      if shelf.id != "servers" { StartUseIt(name: shelf.name, isModel: false, hasComputer: hasComputer, store: store) }
    }
    .frame(maxWidth: 560)
    .frame(maxWidth: .infinity)
  }

  private struct Size: Identifiable {
    var size: StartCatalog.Size
    var id: Int { size.memory }
  }

  private var sizes: some View {
    StartPairs(items: catalog.sizes.map(Size.init)) { item in
      VStack(alignment: .leading, spacing: 2) {
        Text("\(item.size.memory) GB memory")
          .font(.headline)
          .foregroundStyle(ThemePalette.text)
        Text("From \(item.size.cores) cores and \(item.size.disk) GB disk")
          .font(.footnote)
          .foregroundStyle(ThemePalette.secondaryText)
      }
      .padding(14)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .startCard()
    }
  }

  @ViewBuilder private func shown(_ sample: StartCatalog.Sample) -> some View {
    if shelf.id != "voice" {
      VStack(alignment: .leading, spacing: 2) {
        Text("You ask")
          .font(.footnote)
          .foregroundStyle(ThemePalette.secondaryText)
        Text(sample.ask)
          .font(.callout)
          .foregroundStyle(ThemePalette.text)
      }
      .fixedSize(horizontal: false, vertical: true)
      .padding(14)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(ThemePalette.accent.opacity(0.1), in: .rect(cornerRadius: 18, style: .continuous))
    }
    switch shelf.id {
    case "voice":
      StartVoice(sample: sample)
        .id(sample.id)
      words("“\(sample.text ?? "")”")
      StartNote("\(sample.voice ?? ""), one of our \(sample.kind ?? "") voices. Made earlier.")
    case "search":
      ForEach(Array((sample.results ?? []).enumerated()), id: \.offset) { _, found in
        Button { if let url = URL(string: found.url) { openURL(url) } } label: {
          VStack(alignment: .leading, spacing: 4) {
            Text(found.says)
              .font(.callout)
              .foregroundStyle(ThemePalette.text)
            Text(verbatim: found.site)
              .font(.footnote)
              .foregroundStyle(ThemePalette.accent)
          }
          .multilineTextAlignment(.leading)
          .padding(14)
          .frame(maxWidth: .infinity, alignment: .leading)
          .startCard()
          .openCodeTapTarget()
        }
        .openCodePressStyle()
        .accessibilityAddTraits(.isLink)
      }
    default:
      ForEach(sample.files, id: \.self) { file in
        StartPicture(file: file, description: sample.title, fills: true)
          .aspectRatio(1.25, contentMode: .fit)
          .clipShape(.rect(cornerRadius: 18, style: .continuous))
      }
      if let text = sample.text { words(Self.plain(text)) }
    }
  }

  private func words(_ text: String) -> some View {
    Text(text)
      .font(.callout)
      .foregroundStyle(ThemePalette.text)
      .fixedSize(horizontal: false, vertical: true)
  }

  /// The model's own words without its markup.
  static func plain(_ text: String) -> String {
    text.replacing("**", with: "").replacing(/(?m)^\s*\*\s+/, with: "• ")
  }
}

/// Chat before there is a computer: a sample to look at, and the way to an own one.
struct SampleChatView: View {
  let catalog: StartCatalog?
  /// To a model on this iPhone, for somebody without a computer.
  let onPhoneModels: () -> Void
  let onConnect: () -> Void

  var body: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          StartNote("A sample chat, only to look at. The picture and the answer are real.")
            .padding(10)
            .startCard()
          mine("A little fox planter on a sunny balcony, please")
          Text("Here it is.")
            .font(.body)
            .foregroundStyle(ThemePalette.text)
          if let picture = catalog?.samples(of: "imagine").first(where: { $0.id == "imagine-maker" }) {
            StartPicture(file: picture.coverFile, description: picture.short, fills: true)
              .aspectRatio(1.25, contentMode: .fit)
              .clipShape(.rect(cornerRadius: 18, style: .continuous))
          }
          if let searches = catalog?.samples(of: "search"), let search = searches.first(where: { $0.id == "search-shop" }) ?? searches.first {
            mine(search.ask)
            StartAnswerCard(sample: search, showsAsk: false)
          }
        }
        .padding(20)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
      }
      VStack(spacing: 8) {
        StartButton("Connect my computer", action: onConnect)
        StartButton("Use a model on this iPhone", isPrimary: false, action: onPhoneModels)
          .accessibilityIdentifier("start-phone-models")
      }
        .frame(maxWidth: 560)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }
    .background(ThemePalette.canvas)
    .screenName("Sample Chat")
  }

  private func mine(_ text: String) -> some View {
    Text(text)
      .font(.body)
      .foregroundStyle(ThemePalette.text)
      .fixedSize(horizontal: false, vertical: true)
      .padding(.horizontal, 14)
      .padding(.vertical, 10)
      .background(ThemePalette.accent.opacity(0.12), in: .rect(cornerRadius: 18, style: .continuous))
      .frame(maxWidth: 300, alignment: .trailing)
      .frame(maxWidth: .infinity, alignment: .trailing)
  }
}
