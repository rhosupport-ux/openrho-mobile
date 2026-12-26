import ComposableArchitecture
import SwiftUI

/// One step: tap and it grows open to the files it touched; tap a file for its change.
struct CalmStepView<Full: View>: View {
  let line: StepLine
  let entryID: String
  let disclosure: TranscriptDisclosureState
  @ViewBuilder let full: (String, OpenCodeToolCall) -> Full
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.transcriptTimelineGate) private var timelineGate
  @ScaledMetric(relativeTo: .subheadline) private var signSize: CGFloat = 18

  var body: some View {
    let key = "step:\(line.id)"
    let expanded = disclosure.tools.contains(key)
    let running = line.isRunning
    let still = !running || reduceMotion || timelineGate?.isPaused == true
    VStack(alignment: .leading, spacing: 0) {
      Button {
        disclosure.toggle(\.tools, key, in: entryID, crossFades: true)
      } label: {
        HStack(spacing: 10) {
          StepSign(name: line.step.sign, isStill: still, draws: running)
            .frame(width: signSize, height: signSize)
            .phaseAnimator(still ? [false] : [false, true]) { sign, out in
              sign.opacity(out ? 0.55 : 1).scaleEffect(out ? 0.88 : 1)
            } animation: { _ in .easeInOut(duration: 1.2) }
          (Text(line.verb).bold() + Text(" \(line.thing)"))
            .font(.subheadline)
            .lineLimit(1)
            .modifier(RunningLight(isActive: !still))
          Spacer(minLength: 6)
          if line.isFailed { Text("Failed").font(.footnote.weight(.medium)).foregroundStyle(ThemePalette.stopped) }
          if line.isDenied { Text("Denied").font(.footnote).foregroundStyle(ThemePalette.secondaryText) }
          if !running { QuietCounts(changed: line.changed) }
          if running { RhoBall() }
        }
        .foregroundStyle(running ? ThemePalette.text : ThemePalette.secondaryText)
        .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityElement(children: .ignore)
      .accessibilityAddTraits(.isButton)
      .accessibilityLabel(line.spoken)
      .accessibilityValue(expanded ? "Expanded" : "Collapsed")
      if expanded {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(line.calls, id: \.callID) { call in fileRow(call) }
        }
        .padding(.leading, 28)
        .disclosedTransition()
      }
    }
  }

  private func fileRow(_ call: OpenCodeToolCall) -> some View {
    let key = "file:\(call.callID)"
    let expanded = disclosure.tools.contains(key)
    let changes = StepLine.changes(call)
    return VStack(alignment: .leading, spacing: 0) {
      Button {
        disclosure.toggle(\.tools, key, in: entryID, crossFades: true)
      } label: {
        HStack(spacing: 8) {
          Text(call.subtitle ?? call.displayName)
            .font(TranscriptMetrics.toolFont)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: 6)
          QuietCounts(changed: (changes.count { $0.added }, changes.count { !$0.added }))
          Image(systemName: expanded ? "chevron.down" : "chevron.right")
            .font(.caption)
            .foregroundStyle(ThemePalette.tertiaryText)
        }
        .foregroundStyle(ThemePalette.text)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityValue(expanded ? "Expanded" : "Collapsed")
      if expanded {
        Group {
          if changes.isEmpty || call.error != nil {
            full(call.callID, call)
          } else {
            ChangeLines(changes: changes)
          }
        }
        .padding(.top, TranscriptMetrics.compact)
        .disclosedTransition()
      }
    }
  }
}

/// Scrolled away, one line stays at the bottom: what is happening now; tap to be there.
/// Its own view, so `items` is read only while it shows.
struct NowStepLine: View {
  let store: StoreOf<SessionFeature>
  let action: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ScaledMetric(relativeTo: .subheadline) private var signSize: CGFloat = 18

  var body: some View {
    if let line = StepLine.inWork(store.items) {
      Button(action: action) {
        HStack(spacing: 8) {
          StepSign(name: line.step.sign, isStill: reduceMotion)
            .frame(width: signSize, height: signSize)
          (Text(line.verb).bold() + Text(" \(line.thing)"))
            .font(.subheadline)
            .lineLimit(1)
          RhoBall()
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 14)
        .frame(minHeight: 34)
        .openCodeGlass(in: .capsule, interactive: true)
        .padding(.vertical, 5)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(line.spoken)
      .accessibilityHint("Scrolls to latest")
    }
  }
}

/// Green and red, only once the reader asked for them.
private struct ChangeLines: View {
  let changes: [StepLine.Change]

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(changes.enumerated()), id: \.offset) { _, change in
        Text(verbatim: (change.added ? "+ " : "- ") + change.text)
          .font(TranscriptMetrics.toolFont)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, TranscriptMetrics.standard)
          .background((change.added ? Color.green : Color.red).opacity(0.14))
          .accessibilityLabel("\(change.added ? "Added" : "Removed"): \(change.text)")
      }
    }
    .textSelection(.enabled)
    .padding(.vertical, TranscriptMetrics.compact)
  }
}

private struct QuietCounts: View {
  let changed: (added: Int, removed: Int)

  var body: some View {
    let text = [changed.added > 0 ? "+\(changed.added)" : nil, changed.removed > 0 ? "-\(changed.removed)" : nil]
      .compactMap { $0 }.joined(separator: "  ")
    if !text.isEmpty {
      Text(verbatim: text).font(.footnote).monospacedDigit().foregroundStyle(ThemePalette.tertiaryText)
    }
  }
}

/// Rho's blue ball, beside the one step in work.
struct RhoBall: View {
  var body: some View {
    Circle()
      .fill(RadialGradient(
        colors: [Color(red: 0.95, green: 0.98, blue: 1), Color(red: 0.44, green: 0.77, blue: 1), Color(red: 0.06, green: 0.31, blue: 0.88)],
        center: UnitPoint(x: 0.34, y: 0.3), startRadius: 0, endRadius: 6
      ))
      .frame(width: 8, height: 8)
      .accessibilityHidden(true)
  }
}

/// The step's own sign, drawn by the state symbols' player.
struct StepSign: UIViewRepresentable {
  var name: String
  var isStill: Bool
  var draws = false

  func makeUIView(context: Context) -> StateSymbolUIView {
    let view = StateSymbolUIView()
    view.drawings = .steps
    view.drawsOnArrival = draws
    return view
  }

  func updateUIView(_ view: StateSymbolUIView, context: Context) {
    view.isStill = isStill
    view.name = name
  }
}

/// A soft light runs through the words: dimmed except where it passes.
private struct RunningLight: ViewModifier {
  var isActive: Bool

  func body(content: Content) -> some View {
    if isActive {
      content.mask {
        TimelineView(.animation(minimumInterval: AmbientRate.foreground.minimumInterval)) { context in
          let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.6) / 2.6
          LinearGradient(
            colors: [.black.opacity(0.5), .black, .black.opacity(0.5)],
            startPoint: UnitPoint(x: phase * 1.7 - 0.7, y: 0.5),
            endPoint: UnitPoint(x: phase * 1.7, y: 0.5)
          )
        }
      }
    } else {
      content
    }
  }
}
