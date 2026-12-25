// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import ComposableArchitecture
import Foundation
import SwiftUI

/// The Resonance onboarding's root: the field under every page, the page the
/// store says shows, the scanner's camera over the field, and the Add Server
/// sheet and deep link alert over it all. Only this file reads
/// `AppFeature.State.resonanceScreen` and sends `ResonanceFeature` actions.
struct ResonanceView: View {
  @Bindable var store: StoreOf<AppFeature>
  /// The first start's pages or the tabs lie over it: the field rests.
  var isCovered = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.colorSchemeContrast) private var colorSchemeContrast
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  /// The field's touch channel, one for the view's life.
  @State private var fieldInput = ResonanceFieldInput()
  /// Where the onboarding title lands; the field clears it instead of the design's 491.
  @State private var titleTop: CGFloat?

  var body: some View {
    GeometryReader { proxy in
      let screen = store.resonanceScreen
      // The reader stays inside the safe area so it reports it; the pages ignore it.
      let insets = proxy.safeAreaInsets
      let geometry = ResonanceGeometry(
        size: CGSize(width: proxy.size.width + insets.leading + insets.trailing, height: proxy.size.height + insets.top + insets.bottom),
        safeTop: insets.top
      )
      let palette = ResonancePalette.make(
        dark: colorScheme == .dark,
        increasedContrast: colorSchemeContrast == .increased
      )
      let pagePalette = screen.isOverCamera
        ? palette.overCamera(increasedContrast: colorSchemeContrast == .increased)
        : palette
      // The first page scrolls under the mark where its words and ways in don't fit.
      let flowsOnboarding = ResonanceOpeningPage.flows(height: geometry.size.height, dynamicTypeSize: dynamicTypeSize)
      let measuredTextTop = screen.fieldPage == .onboarding
        ? titleTop ?? geometry.bottomAnchored(ResonanceOpeningPage.titleTop) : nil
      let pageID = pageKind(screen.page)
      let scene = ResonanceFieldScene.make(
        screen,
        geometry: geometry,
        measuredTextTop: measuredTextTop,
        isAccessibilitySize: dynamicTypeSize.isAccessibilitySize || (screen.fieldPage == .onboarding && flowsOnboarding),
        highContrast: colorSchemeContrast == .increased
      )

      ZStack {
        palette.canvas

        if screen.isOverCamera {
          ResonanceCameraFeed(isRunning: scenePhase == .active) { code in
            store.send(.resonance(.codeFound(code)))
          }
          ResonanceViewfinder(
            center: CGPoint(x: geometry.midX, y: geometry.placement(.scanLive).markY),
            isLocked: screen.isLocked,
            palette: palette
          )
        }

        ZStack {
          ResonanceFieldView(scene: scene, input: fieldInput, isCovered: isCovered)
          ResonanceOrb(page: screen.page, scene: scene, palette: palette, isCovered: isCovered)
        }
        // The deep link alert puts the field out of focus with the page (the design's `.fx` blur).
        .blur(radius: pageBlur(for: screen))
        .animation(ResonanceTunables.glide.animation(reduceMotion: reduceMotion), value: pageBlur(for: screen))

        // A page's words don't take touches, so a finger on them reaches the
        // field; the sheet and the alert stop it.
        Color.clear
          .contentShape(.rect)
          .resonanceFieldTouches(fieldInput)
          .allowsHitTesting(screen.deepLink == nil && !screen.isManualOpen)

        ZStack {
          page(screen, geometry: geometry, palette: pagePalette)
            // Over the camera the glass is the dark one in either theme, as the design draws it.
            .environment(\.colorScheme, screen.isOverCamera ? .dark : colorScheme)
            .id(pageID)
            .transition(pageTransition(onboarding: pageID == .onboarding))
        }
        .animation(ResonanceTunables.enter.animation(reduceMotion: reduceMotion), value: pageID)
        // The alert softens the page under it; the field softens itself.
        .blur(radius: pageBlur(for: screen))
        .animation(ResonanceTunables.glide.animation(reduceMotion: reduceMotion), value: pageBlur(for: screen))

        if screen.isManualOpen {
          ResonanceManualSheet(
            screen: screen,
            geometry: geometry,
            palette: palette,
            link: $store.serverURL,
            name: $store.serverName,
            onCancel: { store.send(.resonance(.manualCancelTapped)) },
            onPaste: { store.send(.resonance(.manualPasteTapped)) },
            onConnect: { store.send(.resonance(.connectTapped)) }
          )
          .transition(sheetTransition(height: geometry.size.height - (
            dynamicTypeSize.isAccessibilitySize
              ? geometry.top + ResonanceGeometry.accessibleBand
              : geometry.bottomAnchored(372)
          )))
        }

        if let deepLink = screen.deepLink {
          ResonanceDeepLinkAlert(
            deepLink: deepLink,
            geometry: geometry,
            palette: palette,
            onCancel: { store.send(.pairingCancelled(id: deepLink.id)) },
            onPair: { store.send(.pairingConfirmed(id: deepLink.id)) }
          )
          .transition(alertTransition)
        }
      }
      .ignoresSafeArea()
      .coordinateSpace(.named(ResonanceFieldView.coordinateSpace))
      .animation(ResonanceTunables.sheet.animation(reduceMotion: reduceMotion), value: screen.isManualOpen)
      .animation(ResonanceTunables.alert.animation(reduceMotion: reduceMotion), value: screen.deepLink != nil)
      .onAppear {
        ResonanceTunables.register()
        fieldInput.prepare()
        store.send(.resonance(.appeared))
      }
      .onDisappear {
        fieldInput.touchEnded()
        store.send(.resonance(.disappeared))
      }
      .onChange(of: scenePhase) { _, phase in
        if phase == .active {
          store.send(.resonance(.sceneBecameActive))
        } else {
          fieldInput.touchEnded()
        }
      }
      .tuningContext(.resonance)
      .screenName("Onboarding")
    }
  }

  /// What shows, by kind: a pairing step change keeps the page and its place.
  private enum PageID: Hashable {
    case onboarding, scan, pairing, connected, failure
  }

  private func pageKind(_ page: ResonanceScreen.Page) -> PageID {
    switch page {
    case .onboarding: .onboarding
    case .scan: .scan
    case .pairing: .pairing
    case .connected: .connected
    case .failure: .failure
    }
  }

  @ViewBuilder
  private func page(
    _ screen: ResonanceScreen, geometry: ResonanceGeometry, palette: ResonancePalette
  ) -> some View {
    switch screen.page {
    case .onboarding:
      ResonanceOpeningPage(
        geometry: geometry,
        palette: palette,
        flows: ResonanceOpeningPage.flows(height: geometry.size.height, dynamicTypeSize: dynamicTypeSize),
        measuredTitleTop: $titleTop,
        onShow: { store.send(.start(.go(.show))) },
        onSkip: { store.send(.start(.go(.choose))) }
      )
      // Straight from the pages over it to the scanner: its words don’t flash by.
      .opacity(isCovered ? 0 : 1)
    case .scan:
      ResonanceScanPage(
        screen: screen,
        geometry: geometry,
        palette: palette,
        onCancel: { store.send(.resonance(.cancelScanTapped)) },
        onPaste: { store.send(.pastePairingCodeTapped) },
        onOpenSettings: { store.send(.resonance(.openSettingsTapped)) },
        onLabViewfinderTap: labViewfinderTap
      )
    case .pairing:
      ResonancePairingPage(
        screen: screen,
        geometry: geometry,
        palette: palette,
        onCancel: { store.send(.resonance(.cancelPairingTapped)) }
      )
    case .connected:
      ResonanceConnectedPage(screen: screen, geometry: geometry, palette: palette)
        .overlay { ConfettiFall().ignoresSafeArea() }
    case .failure:
      ResonanceFailurePage(
        screen: screen,
        geometry: geometry,
        palette: palette,
        onCancel: { store.send(.resonance(.failureCancelTapped)) },
        onTryAgain: { store.send(.resonance(.tryAgainTapped)) },
        onCopyErrorReport: {
          guard let report = store.state.errorReport(
            appVersion: AppVersion.current.version,
            build: AppVersion.current.build,
            generatedAt: .now
          ) else { return }
          store.send(.copyTextTapped(report))
        }
      )
      .task(id: store.errorContext?.attempt) { store.send(.loadInstantDiagnosis) }
    }
  }

  /// The DEBUG lab's stand-in camera reads the clipboard when its finder is tapped.
  private var labViewfinderTap: (() -> Void)? {
    #if DEBUG
    guard ProcessInfo.processInfo.environment["OPENCODE_LAB_CAMERA"] != nil else { return nil }
    return { store.send(.resonance(.labViewfinderTapped)) }
    #else
    return nil
    #endif
  }

  /// The design's page change (`[data-view]` in style.css): a page leaving
  /// fades out moving 10 pt down (the onboarding page 8 pt up), and the new
  /// one fades in from 10 pt below, its fade .12 s and its travel .08 s behind.
  private func pageTransition(onboarding: Bool) -> AnyTransition {
    let enter = ResonanceTunables.enter
    let exit = ResonanceTunables.exit
    return .asymmetric(
      insertion: .opacity
        .animation(enter.animation(reduceMotion: reduceMotion, delay: reduceMotion ? 0 : 0.12))
        .combined(with: .offset(y: MotionReduce.offset(10, reduceMotion: reduceMotion))
          .animation(enter.animation(reduceMotion: reduceMotion, delay: reduceMotion ? 0 : 0.08))),
      removal: .opacity
        .animation(exit.animation(reduceMotion: reduceMotion))
        .combined(with: .offset(y: MotionReduce.offset(onboarding ? -8 : 10, reduceMotion: reduceMotion))
          .animation(exit.animation(reduceMotion: reduceMotion)))
    )
  }

  /// The Add Server sheet rises from below on `sheet`; the scrim comes with
  /// it, as both live in the sheet view.
  private func sheetTransition(height: CGFloat) -> AnyTransition {
    let animation = ResonanceTunables.sheet.animation(reduceMotion: reduceMotion)
    let rise = MotionReduce.offset(height, reduceMotion: reduceMotion)
    return .asymmetric(
      insertion: .opacity.animation(animation).combined(with: .offset(y: rise).animation(animation)),
      removal: .opacity.animation(animation).combined(with: .offset(y: rise).animation(animation))
    )
  }

  /// The deep link alert arrives out of a 0.9 scale and fades on `alert`.
  private var alertTransition: AnyTransition {
    let animation = ResonanceTunables.alert.animation(reduceMotion: reduceMotion)
    return .opacity
      .animation(animation)
      .combined(with: .scale(scale: MotionReduce.scale(0.9, reduceMotion: reduceMotion)).animation(animation))
  }

  private func pageBlur(for screen: ResonanceScreen) -> CGFloat {
    MotionReduce.blur(
      screen.deepLink == nil ? 0 : CGFloat(ResonanceTunables.deepLinkBlur.value),
      reduceMotion: reduceMotion
    )
  }
}

/// Our orb at the field's source: at rest it thinks, pairing it searches, and
/// it ends in a check or a no.
private struct ResonanceOrb: View {
  let page: ResonanceScreen.Page
  let scene: ResonanceFieldScene
  let palette: ResonancePalette
  let isCovered: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  /// The orb's radius takes this much of its square; the rest is room for its balls.
  private static let side = ResonanceGeometry.orbRadius / 0.315

  var body: some View {
    RhoOrbAtWork(
      state, size: Self.side, word: "", showsWord: false, ink: palette.fg, ball: palette.ctaBackground,
      isHidden: isCovered || scene.isLive
    )
    // With Reduce Motion the component sets its word beside it; there is none here.
    .frame(width: Self.side, height: Self.side, alignment: .leading)
    .scaleEffect(scene.orb / ResonanceGeometry.orbRadius)
    .opacity(scene.isLive ? 0 : 1)
    .position(scene.mark)
    .animation(ResonanceTunables.glide.animation(reduceMotion: reduceMotion), value: scene)
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private var state: RhoOrbState {
    switch page {
    case .onboarding, .scan: .thinking
    case .pairing: .searching
    case .connected: .done
    case .failure: .failed
    }
  }
}

/// The opening: what OpenRho is, and the way on, over the field. Nobody lands
/// in pairing; `StartView` leads from here. Its words hang from the actions, so
/// larger Dynamic Type raises the title, which the field then clears.
private struct ResonanceOpeningPage: View {
  let geometry: ResonanceGeometry
  let palette: ResonancePalette
  /// `flows(height:dynamicTypeSize:)` for this screen.
  let flows: Bool
  @Binding var measuredTitleTop: CGFloat?
  let onShow: () -> Void
  let onSkip: () -> Void

  /// The actions' 28 pt inset, their 100 pt (Show me and Skip) and the design's 23 pt over them.
  private static let wordsBottom: CGFloat = 151
  /// Where that puts the title on the design's 844 pt screen, until it is measured.
  static let titleTop: CGFloat = 612

  /// Text too large, or a screen too short, for the words to clear the mark: they scroll under it instead.
  static func flows(height: CGFloat, dynamicTypeSize: DynamicTypeSize) -> Bool {
    height < 600 || dynamicTypeSize.isAccessibilitySize
  }

  var body: some View {
    if flows {
      ResonanceAccessibleFlow(geometry: geometry) { EmptyView() } content: { words } actions: { actions }
    } else {
      ZStack(alignment: .bottom) {
        words
          .frame(maxHeight: .infinity, alignment: .bottom)
          .padding(.bottom, Self.wordsBottom)
        ResonanceActions(bottom: 28) { actions }
      }
      .frame(maxWidth: 390)
      .frame(maxWidth: .infinity)
    }
  }

  @ViewBuilder private var actions: some View {
    ResonancePrimaryButton("Show me", palette: palette, action: onShow)
    ResonanceQuietButton("Skip", palette: palette, action: onSkip)
  }

  private var words: some View {
    ResonanceMessage(
      title: "This is OpenRho.", subtitle: AttributedString("Tell it what you want.\nIt does the work, on your own computer."),
      palette: palette
    )
    .allowsHitTesting(false)
    .onGeometryChange(for: CGFloat.self) {
      $0.frame(in: .named(ResonanceFieldView.coordinateSpace)).minY
    } action: { top in
      // Flowing words scroll; the field keeps its band.
      measuredTitleTop = flows ? nil : top
    }
  }
}
