import SwiftUI

/// The timers this session set, on its sheet: what, when next, Pause and Delete.
struct SessionTimersCard<Fill: ShapeStyle>: View {
  let timers: [SessionTimer]
  let fill: Fill
  let onPause: (SessionTimer) -> Void
  let onDelete: (SessionTimer) -> Void
  @State private var deleting: SessionTimer?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Timers")
        .font(.callout)
        .foregroundStyle(.secondary)
        .frame(minHeight: 40)
        .accessibilityAddTraits(.isHeader)
      ForEach(timers) { timer in
        Divider()
        row(timer)
      }
    }
    .padding(.horizontal, 16)
    .background(fill, in: .rect(cornerRadius: 20, style: .continuous))
    .accessibilityIdentifier("session-sheet-timers")
    .alert("Delete this timer?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { timer in
      Button("Delete", role: .destructive) { onDelete(timer) }
      Button("Cancel", role: .cancel) {}
    } message: { timer in
      Text(timer.name)
    }
  }

  private func row(_ timer: SessionTimer) -> some View {
    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 2) {
        Text(timer.name).font(.callout).lineLimit(2)
        Text(timer.line()).font(.footnote).foregroundStyle(.secondary)
        if timer.lastRunFailed {
          Text("The last run failed").font(.footnote).foregroundStyle(ThemePalette.stopped)
        }
      }
      .accessibilityElement(children: .combine)
      Spacer(minLength: 8)
      Menu {
        Button(timer.isPaused ? "Resume" : "Pause", systemImage: timer.isPaused ? "play" : "pause") { onPause(timer) }
        Button("Delete Timer", systemImage: "trash", role: .destructive) { deleting = timer }
      } label: {
        Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(.rect)
      }
      .buttonStyle(.plain)
      .foregroundStyle(.secondary)
      .accessibilityLabel("Options for \(timer.name)")
      .accessibilityIdentifier("session-timer-\(timer.id)")
    }
    .padding(.vertical, 6)
  }
}

nonisolated extension SessionTimer {
  /// "Every 5 minutes · Next: 4:00 PM". Without a time of its own it says what it waits for.
  func line(now: Date = .now, calendar: Calendar = .current) -> String {
    if isPaused { return "Paused" }
    if trigger.type == "event" { return "Waits for \(trigger.event ?? "something to happen")" }
    let time = next.map { next in
      let today = calendar.isDate(next, inSameDayAs: now)
      return "Next: " + next.formatted(today ? .dateTime.hour().minute() : .dateTime.month(.abbreviated).day().hour().minute())
    }
    return [trigger.every.map { "Every \($0)" }, time].compactMap(\.self).joined(separator: " · ")
  }
}
