import AVFoundation
import ComposableArchitecture
import SwiftUI
import UIKit

/// “Let This Phone Add Keys” over Settings: the computer's code by camera, or
/// six digits here and four there, then the success the computer itself
/// confirmed. Everything on this page is a credential surface.
struct KeyDoorView: View {
  let store: StoreOf<KeyDoorFeature>

  var body: some View {
    NavigationStack {
      content
        .navigationTitle(KeyDoorWords.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { store.send(.closed) }
              .accessibilityIdentifier("keydoor-cancel")
          }
        }
        .toolbarColorScheme(store.step == .scan ? .dark : nil, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarBackground(store.step == .scan ? Color.black : ThemePalette.canvas, for: .navigationBar)
    }
    .hidesFromScreenshots()
    .screenName("Settings › Keys › Let This Phone Add Keys")
    .accessibilityIdentifier("keydoor")
  }

  @ViewBuilder
  private var content: some View {
    switch store.step {
    case .scan:
      KeyDoorScanner(
        onScanned: { store.send(.codeRead($0)) },
        onDigits: { store.send(.noCameraTapped) }
      )
      .environment(\.colorScheme, .dark)
    case .meeting:
      ProgressView("Connecting")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(ThemePalette.canvas)
    case let .digits(step):
      KeyDoorDigits(
        step: step,
        onAnswer: { store.send(.answerTyped($0)) },
        onScan: { store.send(.scanInsteadTapped) }
      )
    case .connecting, .connected, .failed(_):
      moment
    }
  }

  private var moment: some View {
    VStack(spacing: 0) {
      SuccessMoment(state: momentState, celebration: store.celebration) {
        store.send(.finished)
      }
      .id(store.attempt)
      if case .failed = store.step {
        Button("Try Again") { store.send(.retryTapped) }
          .openCodePrimaryButton()
          .frame(maxWidth: 480)
          .padding(24)
          .accessibilityIdentifier("keydoor-retry")
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(ThemePalette.canvas)
  }

  private var momentState: SuccessState {
    let name = store.server.friendlyName
    switch store.step {
    case let .failed(problem):
      return .failed(words: problemWords(problem, name))
    case let .connecting(done):
      return .connecting(words: KeyDoorWords.connecting(name), done: done, of: KeyDoorFeature.steps)
    default:
      return .connected(words: KeyDoorWords.connected(name))
    }
  }

  private func problemWords(_ problem: KeyDoorFeature.Problem, _ name: String) -> String {
    switch problem {
    case .otherCode: KeyDoorWords.otherCode
    case .unsupported: KeyDoorWords.unsupported(name)
    case .closed: KeyDoorWords.closed()
    case .notThatComputer: KeyDoorWords.notThatComputer(name)
    case .wrongDigits: KeyDoorWords.wrongDigits
    case .unreachable: KeyDoorWords.unreachable(name)
    case .other: KeyDoorWords.other
    }
  }
}

/// The camera for the computer's code, and the way past it without one.
private struct KeyDoorScanner: View {
  let onScanned: (String) -> Void
  let onDigits: () -> Void
  @State private var cameraAccess = AVCaptureDevice.authorizationStatus(for: .video)
  @Environment(\.openURL) private var openURL

  private var isAccessDenied: Bool {
    cameraAccess == .denied || cameraAccess == .restricted
  }

  var body: some View {
    ZStack {
      Color.black.ignoresSafeArea()

      if !PairingScannerView.isCameraAvailable {
        fallback(symbol: "camera.metering.unknown", message: KeyDoorWords.withoutCamera())
      } else if isAccessDenied {
        fallback(symbol: "camera.fill", message: KeyDoorWords.cameraOff(), settings: true)
      } else {
        if cameraAccess == .authorized {
          QRCodeCamera(scansOnce: true, onScanned: onScanned)
            .ignoresSafeArea()
        }
        viewfinder
      }
    }
    .task {
      guard cameraAccess == .notDetermined, PairingScannerView.isCameraAvailable else { return }
      _ = await AVCaptureDevice.requestAccess(for: .video)
      cameraAccess = AVCaptureDevice.authorizationStatus(for: .video)
    }
    .accessibilityIdentifier("keydoor-scanner")
  }

  private var viewfinder: some View {
    VStack(spacing: 24) {
      Spacer()
      RoundedRectangle(cornerRadius: 28, style: .continuous)
        .strokeBorder(.white.opacity(0.9), lineWidth: 3)
        .frame(width: 250, height: 250)
        .accessibilityHidden(true)
      Spacer()
      VStack(spacing: 10) {
        Text(KeyDoorWords.hint())
          .font(.subheadline)
          .multilineTextAlignment(.center)
          .fixedSize(horizontal: false, vertical: true)
        Text(KeyDoorWords.noCamera)
          .font(.footnote)
          .foregroundStyle(.white.opacity(0.7))
        Button(KeyDoorWords.useDigits) { onDigits() }
          .font(.headline)
          .foregroundStyle(.black)
          .padding(.horizontal, 20)
          .frame(minHeight: 50)
          .background(.white, in: .capsule)
          .accessibilityIdentifier("keydoor-use-digits")
      }
      .foregroundStyle(.white)
      .padding(16)
      .background(.black.opacity(0.65), in: .rect(cornerRadius: 18))
      .padding(.horizontal, 24)
      .padding(.bottom, 24)
    }
  }

  private func fallback(symbol: String, message: String, settings: Bool = false) -> some View {
    VStack(spacing: 16) {
      Image(systemName: symbol)
        .font(.largeTitle)
        .foregroundStyle(.white.opacity(0.75))
        .accessibilityHidden(true)
      Text(KeyDoorWords.title)
        .font(.headline)
        .foregroundStyle(.white)
      Text(message)
        .font(.subheadline)
        .foregroundStyle(.white.opacity(0.75))
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
      VStack(spacing: 12) {
        if settings {
          Button("Open Settings") {
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
          }
          .foregroundStyle(.black)
          .frame(maxWidth: .infinity)
          .openCodePrimaryButton(ownTint: true)
          .tint(.white)
        }
        Button(KeyDoorWords.useDigits) { onDigits() }
          .openCodeSecondaryButton()
          .frame(maxWidth: .infinity)
          .accessibilityIdentifier("keydoor-use-digits")
      }
      .padding(.top, 8)
    }
    .padding(32)
  }
}

/// The six digits to type on the computer, and the four it shows back.
private struct KeyDoorDigits: View {
  let step: KeyDoorFeature.Digits
  let onAnswer: (String) -> Void
  let onScan: () -> Void
  @State private var answer = ""

  var body: some View {
    ScrollView {
      VStack(spacing: 28) {
        VStack(spacing: 12) {
          Text(KeyDoorWords.digitsInstruction)
            .font(.subheadline)
            .foregroundStyle(ThemePalette.secondaryText)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
          Text(verbatim: "\(step.digits.prefix(3)) \(step.digits.suffix(3))")
            .font(.system(.largeTitle, design: .monospaced).weight(.semibold))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(ThemePalette.strongText)
            .accessibilityLabel(step.digits.map { String($0) }.joined(separator: " "))
            .accessibilityIdentifier("keydoor-digits")
        }

        VStack(spacing: 10) {
          Text(KeyDoorWords.answerInstruction)
            .font(.subheadline)
            .foregroundStyle(ThemePalette.secondaryText)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
          SecureField(KeyDoorWords.answerLabel, text: $answer)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .multilineTextAlignment(.center)
            .font(.title2.monospacedDigit())
            .padding(12)
            .background(ThemePalette.houseCard, in: .rect(cornerRadius: 12))
            .frame(maxWidth: 240)
            .accessibilityLabel(KeyDoorWords.answerLabel)
            .accessibilityIdentifier("keydoor-answer")
          if let left = step.left {
            Text(KeyDoorWords.triesLeft(left))
              .font(.footnote)
              .foregroundStyle(ThemePalette.stopped)
          }
        }

        Button(KeyDoorWords.scanInstead) { onScan() }
          .openCodeSecondaryButton()
          .frame(maxWidth: 480)
          .accessibilityIdentifier("keydoor-scan-instead")
      }
      .padding(.horizontal, 24)
      .padding(.vertical, 20)
      .frame(maxWidth: 480)
      .frame(maxWidth: .infinity)
    }
    .background(ThemePalette.canvas)
    .onChange(of: answer) { _, text in
      let digits = String(text.filter(\.isNumber).prefix(KeyDoorFeature.answerLength))
      if digits != text { answer = digits }
      if digits.count == KeyDoorFeature.answerLength {
        onAnswer(digits)
        answer = ""
      }
    }
    .onChange(of: step.left) { _, _ in answer = "" }
    .scrollDismissesKeyboard(.interactively)
  }
}
