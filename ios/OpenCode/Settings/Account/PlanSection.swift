import ComposableArchitecture
import StoreKit
import SwiftUI

/// "Plan" under the account: the plan it has, or the three to buy. Not there at
/// all in a build that sells none.
struct PlanSection: View {
  let store: StoreOf<PlanFeature>
  @State private var managesPlan = false
  @Dependency(\.storePlans.isOn) private var isOn

  private var plan: RhobearPlan? { store.shown.current.flatMap { $0.active ? $0 : nil } }
  private var isBusy: Bool { store.isLoading || store.buying != nil }

  var body: some View {
    if isOn {
      Section {
        if let plan {
          current(plan)
        } else {
          ForEach(store.shown.offers) { offer in row(offer) }
          if store.shown == .init() {
            ProgressView()
              .frame(maxWidth: .infinity)
              .accessibilityLabel("Loading your plan")
          } else {
            if store.shown.error != nil, store.shown.offers.isEmpty {
              Button("Try Again") { store.send(.requested) }.disabled(isBusy)
            }
            Button("Restore Purchases") { store.send(.restoreTapped) }
              .disabled(isBusy)
              .accessibilityIdentifier("plan-restore")
          }
        }
      } header: {
        Text("Plan")
      } footer: {
        footer
      }
    }
  }

  @ViewBuilder private func current(_ plan: RhobearPlan) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text(plan.label ?? "").font(.headline)
      if let credits = plan.credits {
        Text("\(Int(credits.left).formatted()) of \(Int(credits.granted).formatted()) credits left")
          .font(.footnote)
          .foregroundStyle(.secondary)
        if let day = day(credits.periodEnd) {
          Text(credits.renews ? "Renews on \(day)" : "Ends on \(day)")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }
    }
    .accessibilityElement(children: .combine)
    // Only the store that bills a plan can change or cancel it. A plan bought elsewhere is shown and left alone.
    if plan.channel == "apple" {
      Button("Manage Subscription") { managesPlan = true }
        .manageSubscriptionsSheet(isPresented: $managesPlan)
    }
  }

  private func row(_ offer: StoreOffer) -> some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(offer.name).font(.headline)
        Text("\(offer.price) a month")
        if !offer.detail.isEmpty {
          Text(offer.detail)
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }
      .accessibilityElement(children: .combine)
      Spacer(minLength: 0)
      Button { store.send(.buyTapped(offer)) } label: {
        if store.buying == offer.id {
          ProgressView()
        } else {
          Text("Get \(offer.name)")
        }
      }
      .buttonStyle(.borderedProminent)
      .controlSize(.large)
      .disabled(isBusy)
      .accessibilityIdentifier("plan-get-\(offer.name)")
    }
  }

  private var footer: some View {
    VStack(alignment: .leading, spacing: 8) {
      if !store.shown.offers.isEmpty {
        Text("Renews every month at this price until you cancel in your App Store subscriptions.")
        HStack(spacing: 16) {
          Link("Terms", destination: URL(string: "https://rhobear.ai/terms.html")!)
          Link("Privacy", destination: AppLinks.privacyPolicy)
        }
      }
      if let notice = store.shown.notice { Text(notice) }
      if let error = store.shown.error {
        Label(error, systemImage: "exclamationmark.triangle")
          .foregroundStyle(ThemePalette.stopped)
      }
    }
    .font(.footnote)
  }

  private func day(_ iso: String?) -> String? {
    guard let iso, let date = try? Date(iso, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) else { return nil }
    return date.formatted(date: .long, time: .omitted)
  }
}
