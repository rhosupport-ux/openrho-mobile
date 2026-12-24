import ComposableArchitecture
import StoreKit
import SwiftUI

/// "Your plan" on You: the plan the account has, and the way out of it. Not
/// there without a plan, nor in a build that sells none.
struct YourPlan: View {
  let store: StoreOf<PlanFeature>
  let icon: String?
  @State private var asksToKeep = false
  @Dependency(\.storePlans.isOn) private var isOn

  private var plan: RhobearPlan? { store.shown.current.flatMap { isOn && $0.active ? $0 : nil } }

  var body: some View {
    if let plan {
      Text("Your plan")
        .font(.title3.weight(.semibold))
        .foregroundStyle(ThemePalette.strongText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 12)
        .accessibilityAddTraits(.isHeader)
      HStack(spacing: 12) {
        StartPicture(file: icon).frame(width: 40, height: 40)
        VStack(alignment: .leading, spacing: 2) {
          Text(plan.label ?? "").font(.headline).foregroundStyle(ThemePalette.text)
          if let day = plan.day {
            Text(plan.renews ? "Renews \(day)" : "Ends \(day)")
              .font(.footnote)
              .foregroundStyle(ThemePalette.secondaryText)
          }
        }
        .fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 0)
        // Only the store that bills a plan can end it.
        if plan.channel == "apple", plan.renews {
          Button("Cancel plan") { asksToKeep = true }
            .openCodeSecondaryButton()
            .controlSize(.regular)
            .accessibilityIdentifier("you-cancel-plan")
        }
      }
      .padding(14)
      .startCard()
      .sheet(isPresented: $asksToKeep) { KeepOrCancel(plan: plan, onReason: { store.send(.reasonGiven($0)) }) { store.send(.requested) } }
      if let note = plan.note {
        Text(note)
          .font(.footnote)
          .foregroundStyle(ThemePalette.secondaryText)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }
}

/// "Cancel Pro?": what the plan did, what stays, and two buttons that weigh the same.
struct KeepOrCancel: View {
  let plan: RhobearPlan
  let onReason: ([CancelReason]) -> Void
  /// Apple's own page was closed again: the cloud knows what came of it.
  let onReturn: () -> Void
  @State private var why: Set<CancelReason> = []
  @State private var showsApple = false
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        Text("Cancel \(plan.label ?? "your plan")?")
          .font(.title2.weight(.bold))
          .foregroundStyle(ThemePalette.strongText)
          .accessibilityAddTraits(.isHeader)
        if let usage = plan.usage, !usage.lines.isEmpty {
          VStack(alignment: .leading, spacing: 8) {
            Text(usage.day.map { "What you did with it since \($0)" } ?? "What you did with it")
              .font(.headline)
            ForEach(usage.lines, id: \.self) { Text($0) }
          }
        }
        Text(plan.whatStays)
        VStack(alignment: .leading, spacing: 0) {
          Text("Why? Only if you want to say.").font(.headline).padding(.bottom, 4)
          ForEach(CancelReason.allCases, id: \.self) { reason in
            let isPicked = why.contains(reason)
            Button { why.formSymmetricDifference([reason]) } label: {
              HStack(spacing: 12) {
                Image(systemName: isPicked ? "checkmark.square.fill" : "square")
                  .foregroundStyle(isPicked ? ThemePalette.accent : ThemePalette.secondaryText)
                Text(reason.title)
                Spacer(minLength: 0)
              }
              .frame(minHeight: 44)
              .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isPicked ? .isSelected : [])
            .accessibilityIdentifier("plan-why-\(reason.rawValue)")
          }
        }
        VStack(spacing: 12) {
          Button { dismiss() } label: { Text("Keep my plan").frame(maxWidth: .infinity) }
            .accessibilityIdentifier("plan-keep")
          Button { leave() } label: { Text("Cancel at Apple").frame(maxWidth: .infinity) }
            .accessibilityIdentifier("plan-cancel-at-apple")
        }
        .openCodeSecondaryButton()
        .controlSize(.large)
      }
      .foregroundStyle(ThemePalette.text)
      .padding(24)
      .frame(maxWidth: 560)
      .frame(maxWidth: .infinity)
    }
    .background(ThemePalette.canvas)
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
    .screenName("Keep or Cancel")
    .manageSubscriptionsSheet(isPresented: $showsApple)
    .onChange(of: showsApple) { _, isShown in
      guard !isShown else { return }
      onReturn()
      dismiss()
    }
  }
}

extension KeepOrCancel {
  private func leave() {
    onReason(CancelReason.allCases.filter(why.contains))
    showsApple = true
  }
}

nonisolated extension RhobearPlan {
  var renews: Bool { credits?.renews ?? true }
  /// "January 14", from the account.
  var day: String? { planDay(credits?.periodEnd) }

  /// The line under the plan. The end is said only once the store has said it.
  var note: String? {
    if !renews { return day.map { "Your plan ends on \($0). You keep everything until then." } }
    return channel == "apple" ? "Apple holds this plan, so you cancel it on Apple’s own page." : nil
  }

  var whatStays: String {
    guard let day else { return "Credit you bought yourself stays yours." }
    return "Your plan runs until \(day). You keep everything until then. After that the credits from this plan end. Credit you bought yourself stays yours."
  }
}

nonisolated extension RhobearPlan.Usage {
  var day: String? { planDay(since) }

  /// One line for each thing that was done; nothing done is not said.
  var lines: [String] { used.filter { $0.n > 0 }.map { "\($0.n.formatted()) \($0.what)" } }
}

private nonisolated func planDay(_ iso: String?) -> String? {
  guard let iso, let date = try? Date(iso, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) else { return nil }
  return date.formatted(.dateTime.month(.wide).day())
}
