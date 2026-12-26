import ComposableArchitecture
import SwiftUI

/// The first start after its opening: the scenes, how to begin, and the
/// computer. `signIn` is the app's own sign-in; `computers` the account's
/// computers, as they appear, once signed in.
struct StartView<SignIn: View, Computers: View>: View {
  let store: StoreOf<StartFeature>
  let catalog: StartCatalog?
  let isSignedIn: Bool
  @ViewBuilder let signIn: SignIn
  @ViewBuilder let computers: Computers
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var place: Int { store.page.rawValue * 10 + (store.page == .show ? store.scene.rawValue : 0) }

  var body: some View {
    ZStack {
      ThemePalette.canvas.ignoresSafeArea()
      page
        .frame(maxWidth: 480)
        .id(place)
        .transition(.opacity.combined(with: .offset(x: MotionReduce.offset(24, reduceMotion: reduceMotion))))
    }
    .animation(Motion.surface.animation(reduceMotion: reduceMotion), value: place)
    .screenName("First Start")
  }

  @ViewBuilder private var page: some View {
    switch store.page {
    case .open:
      EmptyView()
    case .show where store.usesBar, .choose where store.usesBar, .may, .say:
      StartDrawnView(store: store, catalog: catalog)
    case .show:
      StartScenes(store: store, catalog: catalog)
    case .choose:
      StartFrame(isCentred: true, onBack: back) {
        StartTitle("How do you want to start?")
          .padding(.bottom, 8)
        StartRow(
          title: "Sign in with RHOBEAR", note: "Apple, Google, GitHub or email. It finds your computer by itself",
          action: { store.send(.go(.signIn)) }
        ) { StartPicture(file: catalog?.icons["cub"]).frame(width: 40, height: 40) }
        StartRow(
          title: "Connect my computer", note: "It already has my key or my ChatGPT",
          action: { store.send(.go(.connect)) }
        ) { StartPicture(file: catalog?.icons["driverho"]).frame(width: 40, height: 40) }
      } footer: {
        StartPlain("Just look around") { store.send(.lookAroundTapped) }
      }
    case .signIn:
      StartFrame(isCentred: true, onBack: back) {
        StartTitle("Sign in with RHOBEAR")
        StartLead("New here? The same buttons make your account.")
        signIn
      } footer: {
        StartPlain("Connect my computer") { store.send(.go(.connect)) }
      }
    case .connect:
      StartFrame(isCentred: true, onBack: back) {
        RhoOrbAtWork(.thinking, size: 132, showsWord: false, ink: ThemePalette.text, ball: ThemePalette.orb)
          .accessibilityHidden(true)
        StartTitle("Connect your computer")
        StartLead("OpenRho works on your computer. Connect it, and you can talk to it from anywhere.")
        if isSignedIn {
          Text("Signed in on the computer too? Then it shows up here by itself.")
            .font(.subheadline)
            .foregroundStyle(ThemePalette.text)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .startCard()
          computers
        }
      } footer: {
        StartButton("Scan the code on my computer") { store.send(.asked(.scan)) }
        StartButton("I don’t have it yet: send me the link", isPrimary: false) { store.send(.go(.link)) }
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 4) { connectLater }.fixedSize()
          VStack(spacing: 0) { connectLater }
        }
      }
    case .link:
      StartFrame(isCentred: true, onBack: back) {
        StartTitle("Open this on your computer")
        StartLead("OpenRho is free. Install it, then scan its code from here.")
        Text(verbatim: "rhobear.ai/openrho")
          .font(.title3)
          .foregroundStyle(ThemePalette.accent)
          .textSelection(.enabled)
      } footer: {
        ShareLink(item: AppLinks.download) {
          Text("Send it to myself")
            .font(.headline)
            .frame(maxWidth: .infinity)
        }
        .openCodePrimaryButton()
        .tint(ThemePalette.accent)
        StartButton("It’s installed: scan the code", isPrimary: false) { store.send(.asked(.scan)) }
        StartPlain("Later") { store.send(.lookAroundTapped) }
      }
    }
  }

  @ViewBuilder private var connectLater: some View {
    StartPlain("Type its address") { store.send(.asked(.enterAddress)) }
    StartPlain("Later") { store.send(.lookAroundTapped) }
  }

  private func back() { store.send(.back) }
}

/// Back, the words (they scroll when they don't fit), and what to press at the bottom.
private struct StartFrame<Header: View, Content: View, Footer: View>: View {
  let isCentred: Bool
  let onBack: () -> Void
  @ViewBuilder let header: Header
  @ViewBuilder let content: Content
  @ViewBuilder let footer: Footer

  init(
    isCentred: Bool = false, onBack: @escaping () -> Void, @ViewBuilder header: () -> Header,
    @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer
  ) {
    self.isCentred = isCentred
    self.onBack = onBack
    self.header = header()
    self.content = content()
    self.footer = footer()
  }

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        header
        StartBack(action: onBack)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .frame(minHeight: 48)
      .padding(.horizontal, 8)
      GeometryReader { room in
        ScrollView {
          VStack(spacing: 12) { content }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: room.size.height, alignment: isCentred ? .center : .top)
        }
        .scrollBounceBehavior(.basedOnSize)
      }
      VStack(spacing: 8) { footer }
        .padding(.horizontal, 24)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }
  }
}

extension StartFrame where Header == EmptyView {
  fileprivate init(isCentred: Bool = false, onBack: @escaping () -> Void, @ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
    self.init(isCentred: isCentred, onBack: onBack, header: { EmptyView() }, content: content, footer: footer)
  }
}

struct StartBack: View {
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: "chevron.backward")
        .font(.title3.weight(.medium))
        .foregroundStyle(ThemePalette.text)
        .openCodeTapTarget()
    }
    .openCodePressStyle()
    .accessibilityLabel("Back")
  }
}

private struct StartScenes: View {
  let store: StoreOf<StartFeature>
  let catalog: StartCatalog?

  var body: some View {
    StartFrame(onBack: { store.send(.back) }) {
      HStack(spacing: 5) {
        ForEach(StartFeature.Scene.allCases, id: \.self) { scene in
          Capsule()
            .fill(scene == store.scene ? ThemePalette.accent : ThemePalette.tertiaryText.opacity(0.45))
            .frame(width: scene == store.scene ? 20 : 6, height: 6)
        }
      }
      .accessibilityElement()
      .accessibilityLabel("Step \(store.scene.rawValue + 1) of \(StartFeature.Scene.allCases.count)")
      StartPlain("Skip") { store.send(.go(.choose)) }
        .frame(maxWidth: .infinity, alignment: .trailing)
    } content: {
      StartTitle(words.title, size: 27)
      if let lead = words.lead { StartLead(lead) }
      Spacer(minLength: 0)
      if let catalog {
        VStack(spacing: 12) { scene(catalog) }
      }
      Spacer(minLength: 0)
    } footer: {
      StartButton("Next") { store.send(.next) }
    }
    .contentShape(.rect)
    .gesture(
      DragGesture(minimumDistance: 30).onEnded { drag in
        guard abs(drag.translation.width) > max(60, 2 * abs(drag.translation.height)) else { return }
        store.send(drag.translation.width < 0 ? .next : .back)
      }
    )
  }

  private var words: (title: String, lead: String?) {
    switch store.scene {
    case .job: ("What do you do?", "Only if you want to say. The examples will fit you.")
    case .tools: ("Make a picture, search the web, talk out loud: one app.", nil)
    case .models: ("Use any model: ours, your own key, or free ones on your own computer.", "The model is what it thinks with. Change it whenever you like.")
    case .keep: ("Your chats and files stay with you.", nil)
    case .hands: ("Give it hands.", "Tick what it may use. You can change it later.")
    case .server: ("An agent that never sleeps.", "A server is a computer that stays on. Your agent keeps working there while yours is shut.")
    }
  }

  @ViewBuilder private func scene(_ catalog: StartCatalog) -> some View {
    switch store.scene {
    case .job: StartJobs(store: store, catalog: catalog)
    case .tools: StartTools(store: store, catalog: catalog)
    case .models: StartModels(store: store, catalog: catalog)
    case .keep: StartKeep(sent: store.sent) { store.send(.messageSent) }
    case .hands: StartHands(store: store, catalog: catalog)
    case .server: StartServer(catalog: catalog)
    }
  }
}

struct StartJobs: View {
  let store: StoreOf<StartFeature>
  let catalog: StartCatalog

  var body: some View {
    StartPairs(items: catalog.jobs) { job in
      StartCard(isChosen: store.answers.job == job.id, action: { store.send(.jobPicked(job.id)) }) {
        VStack(spacing: 6) {
          StartPicture(file: job.icon).frame(width: 60, height: 60)
          Text(job.name)
            .font(.callout.weight(.semibold))
            .foregroundStyle(ThemePalette.text)
            .multilineTextAlignment(.center)
        }
      }
    }
    StartNote("We keep this one answer, so your AI knows who it talks to. Change it any time.")
  }
}

private struct StartTools: View {
  private struct Tool: Identifiable { let id, icon, name: String }

  private static let tools = [
    Tool(id: "imagine", icon: "imagine", name: "Picture"),
    Tool(id: "search", icon: "search", name: "Search"),
    Tool(id: "voice", icon: "speech", name: "Voice"),
  ]

  let store: StoreOf<StartFeature>
  let catalog: StartCatalog
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize

  var body: some View {
    let tool = Self.tools.contains { $0.id == store.tool } ? store.tool : "imagine"
    let samples = catalog.samples(of: tool)
    let index = store.state.sampleIndex(tool, in: catalog)
    HStack(spacing: 8) {
      ForEach(Self.tools) { one in
        StartCard(isChosen: tool == one.id, padding: 8, action: { store.send(.toolPicked(one.id)) }) {
          HStack(spacing: 6) {
            if dynamicTypeSize < .xxLarge {
              StartPicture(file: catalog.icons[one.icon]).frame(width: 24, height: 24)
            }
            Text(one.name)
              .font(.subheadline.weight(.semibold))
              .lineLimit(1)
              .minimumScaleFactor(0.7)
              .foregroundStyle(tool == one.id ? ThemePalette.accent : ThemePalette.text)
          }
          .frame(minHeight: 32)
        }
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    if samples.indices.contains(index) { shown(tool, samples[index]) }
    StartPlain("Show me another", leads: true) { store.send(.samplePicked(tool: tool, index: (index + 1) % max(1, samples.count))) }
  }

  @ViewBuilder private func shown(_ tool: String, _ sample: StartCatalog.Sample) -> some View {
    switch tool {
    case "imagine":
      StartPicture(file: sample.coverFile, description: sample.short, fills: true)
        .aspectRatio(1.25, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 18, style: .continuous))
      StartNote("Asked for: \(sample.short ?? sample.title)")
    case "search":
      StartAnswerCard(sample: sample)
      StartNote("Found on the web just like this, with where it was found.")
    default:
      VStack(alignment: .leading, spacing: 12) {
        StartVoice(sample: sample)
          .id(sample.id)
        Text("“\(sample.text ?? "")”")
          .font(.callout)
          .foregroundStyle(ThemePalette.text)
          .fixedSize(horizontal: false, vertical: true)
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .startCard()
      StartNote("Our voice \(sample.voice ?? ""), reading words somebody typed.")
    }
  }
}

private struct StartModels: View {
  let store: StoreOf<StartFeature>
  let catalog: StartCatalog

  var body: some View {
    row("ours", "cub", "Ours", "One account, pay for what you use")
    row("key", "key", "Your own key", "You already pay OpenAI or Anthropic? Use that")
    row("here", "machines", "A free one", "Runs on your computer, costs nothing. We show you how")
  }

  private func row(_ id: String, _ icon: String, _ title: String, _ note: String) -> some View {
    StartRow(title: title, note: note, isChosen: store.brain == id, action: { store.send(.brainPicked(id)) }) {
      StartPicture(file: catalog.icons[icon]).frame(width: 40, height: 40)
    }
  }
}

/// The person's own computer, and the one thing that leaves it: the message, to the model they picked.
private struct StartKeep: View {
  let sent: Int
  let onSend: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    Button(action: onSend) {
      ZStack {
        laptop
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
          .padding([.leading, .bottom], 8)
        GeometryReader { room in
          Path { way in
            way.move(to: CGPoint(x: room.size.width - 146, y: 74))
            way.addQuadCurve(to: CGPoint(x: room.size.width - 64, y: 32), control: CGPoint(x: room.size.width - 142, y: 32))
          }
          .stroke(ThemePalette.secondaryText, style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [0.1, 6]))
          message(in: room.size)
        }
        Image(systemName: "eye")
          .font(.title3)
          .foregroundStyle(ThemePalette.accent)
          .frame(width: 56, height: 56)
          .background(ThemePalette.accent.opacity(0.12), in: .circle)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
          .padding(4)
      }
      .frame(height: 270)
      .openCodeTapTarget()
    }
    .openCodePressStyle()
    .accessibilityLabel("Send a message and watch where it goes")
    StartLead("What you send goes to the model you pick, and to connectors you turn on.")
  }

  /// Once a tap: from the laptop to the eye that reads it.
  @ViewBuilder private func message(in size: CGSize) -> some View {
    if !reduceMotion {
      Image(systemName: "square.and.pencil")
        .font(.footnote)
        .foregroundStyle(ThemePalette.canvas)
        .frame(width: 28, height: 28)
        .background(ThemePalette.accent, in: .circle)
        .keyframeAnimator(initialValue: 0.0, trigger: sent) { dot, way in
          dot
            .opacity(min(1, way * 5))
            .position(x: size.width - 32 - 100 * (1 - way), y: 32 + 90 * (1 - way) * (1 - way))
        } keyframes: { _ in
          LinearKeyframe(1, duration: 0.9, timingCurve: .easeInOut)
          LinearKeyframe(0, duration: 0.25)
        }
    }
  }

  private var laptop: some View {
    VStack(spacing: 0) {
      HStack(spacing: 0) {
        sidebar
        VStack(alignment: .leading, spacing: 8) {
          line(0.62, isMine: false)
          line(0.4, isMine: true)
          line(0.7, isMine: false)
          line(0.46, isMine: true)
          HStack(spacing: 14) {
            ForEach(0..<3, id: \.self) { _ in
              Image(systemName: "folder")
                .font(.title3)
                .foregroundStyle(ThemePalette.accent)
            }
          }
          Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      .frame(width: 250, height: 162)
      .background(ThemePalette.canvas)
      .clipShape(.rect(cornerRadius: 6))
      .padding(7)
      .background(ThemePalette.text, in: .rect(topLeadingRadius: 12, topTrailingRadius: 12))
      UnevenRoundedRectangle(bottomLeadingRadius: 9, bottomTrailingRadius: 9)
        .fill(ThemePalette.secondaryText)
        .frame(width: 292, height: 9)
    }
  }

  private var sidebar: some View {
    VStack(spacing: 9) {
      ForEach(0..<4, id: \.self) { line in
        Capsule()
          .fill(line == 0 ? ThemePalette.accent.opacity(0.6) : ThemePalette.tertiaryText.opacity(0.3))
          .frame(height: 6)
      }
      Spacer(minLength: 0)
    }
    .padding(8)
    .frame(width: 62)
    .background(ThemePalette.houseCard)
  }

  private func line(_ width: CGFloat, isMine: Bool) -> some View {
    Capsule()
      .fill(isMine ? ThemePalette.accent.opacity(0.18) : ThemePalette.houseCard)
      .frame(width: 166 * width, height: 12)
      .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
  }
}

struct StartHands: View {
  private struct Hand: Identifiable {
    let icon, name, does: String
    var isOurs = true
    var id: String { name }
  }

  private static let ours = [
    Hand(icon: "imagine", name: "Imagine", does: "Makes pictures"),
    Hand(icon: "search", name: "Search", does: "Searches the web"),
    Hand(icon: "speech", name: "Voice", does: "Talks out loud"),
    Hand(icon: "shaperho", name: "ShapeRho", does: "Makes 3D prints"),
    Hand(icon: "deskrho", name: "DeskRho", does: "Answers the phone"),
  ]
  private static let common = [
    Hand(icon: "envelope", name: "Gmail", does: "Reads your mail", isOurs: false),
    Hand(icon: "calendar", name: "Calendar", does: "Knows your day", isOurs: false),
    Hand(icon: "folder", name: "Drive", does: "Opens your files", isOurs: false),
    Hand(icon: "mcp-github", name: "GitHub", does: "Works on your code", isOurs: false),
  ]

  let store: StoreOf<StartFeature>
  let catalog: StartCatalog

  var body: some View {
    StartHeading("Ours")
    StartPairs(items: Self.ours, cell: card)
    StartHeading("The common ones")
    StartPairs(items: Self.common, cell: card)
    StartNote(
      store.answers.hands.isEmpty
        ? "You sign in to each one when you turn it on."
        : "\(store.answers.hands.count) picked. You sign in to each one when you turn it on."
    )
  }

  @ViewBuilder private func glyph(_ icon: String) -> some View {
    if icon.hasPrefix("mcp-") {
      Image(icon).renderingMode(.template).resizable().scaledToFit().frame(width: 18, height: 18)
    } else {
      Image(systemName: icon)
    }
  }

  private func card(_ hand: Hand) -> some View {
    let isPicked = store.answers.hands.contains(hand.name)
    return StartCard(isChosen: isPicked, padding: 10, action: { store.send(.handTapped(hand.name)) }) {
      HStack(spacing: 8) {
        if hand.isOurs {
          StartPicture(file: catalog.icons[hand.icon]).frame(width: 32, height: 32)
        } else {
          glyph(hand.icon)
            .foregroundStyle(ThemePalette.text)
            .frame(width: 32, height: 32)
            .background(ThemePalette.tertiaryText.opacity(0.18), in: .rect(cornerRadius: 8, style: .continuous))
            .accessibilityHidden(true)
        }
        VStack(alignment: .leading, spacing: 1) {
          Text(hand.does)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ThemePalette.text)
          Text(verbatim: hand.name)
            .font(.footnote)
            .foregroundStyle(ThemePalette.secondaryText)
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        Image(systemName: isPicked ? "checkmark.square.fill" : "square")
          .foregroundStyle(isPicked ? ThemePalette.accent : ThemePalette.tertiaryText)
          .accessibilityHidden(true)
      }
    }
  }
}

private struct StartServer: View {
  private static let done = ["Report written", "Photos sorted", "Site updated"]

  let catalog: StartCatalog
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var hasArrived = false

  var body: some View {
    HStack(spacing: 8) {
      VStack(spacing: 8) {
        VStack(spacing: 0) {
          UnevenRoundedRectangle(topLeadingRadius: 6, topTrailingRadius: 6)
            .fill(ThemePalette.text)
            .frame(width: 104, height: 7)
          UnevenRoundedRectangle(bottomLeadingRadius: 6, bottomTrailingRadius: 6)
            .fill(ThemePalette.secondaryText)
            .frame(width: 116, height: 7)
        }
        .accessibilityHidden(true)
        StartNote("Yours is shut")
      }
      wire
      VStack(alignment: .leading, spacing: 8) {
        StartPicture(file: catalog.icons["servers"])
          .frame(width: 44, height: 44)
          .frame(maxWidth: .infinity)
        ForEach(Array(Self.done.enumerated()), id: \.offset) { index, line in
          HStack(spacing: 8) {
            Image(systemName: "checkmark")
              .font(.footnote.weight(.semibold))
              .foregroundStyle(ThemePalette.syntaxString)
              .accessibilityHidden(true)
            Text(line)
              .font(.subheadline)
              .foregroundStyle(ThemePalette.text)
          }
          .opacity(hasArrived || reduceMotion ? 1 : 0)
          .animation(Motion.surface.animation(reduceMotion: reduceMotion, delay: 0.4 + 0.8 * Double(index)), value: hasArrived)
        }
      }
      .padding(16)
      .frame(maxWidth: .infinity)
      .startCard()
    }
    .padding(.vertical, 16)
    .onAppear { hasArrived = true }
    StartLead("A server you have shows up here, and you steer it from this \(ThisDevice.casualName).")
  }

  /// The work goes on over there: a dot runs along the wire as each thing gets done.
  private var wire: some View {
    HStack(spacing: 4) {
      ForEach(0..<5, id: \.self) { _ in
        Circle()
          .fill(ThemePalette.accent)
          .frame(width: 2, height: 2)
      }
    }
    .frame(width: 36)
    .overlay {
      if reduceMotion {
        ball
          .offset(x: 14)
      } else {
        ball
          .keyframeAnimator(initialValue: -14.0, trigger: hasArrived) { $0.offset(x: $1) } keyframes: { _ in
            LinearKeyframe(-14, duration: 0.4)
            LinearKeyframe(14, duration: 0.8, timingCurve: .easeInOut)
            MoveKeyframe(-14)
            LinearKeyframe(14, duration: 0.8, timingCurve: .easeInOut)
            MoveKeyframe(-14)
            LinearKeyframe(14, duration: 0.8, timingCurve: .easeInOut)
          }
      }
    }
    .accessibilityHidden(true)
  }

  private var ball: some View {
    Circle()
      .fill(ThemePalette.accent)
      .frame(width: 8, height: 8)
  }
}
