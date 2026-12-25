import Dependencies
import Foundation
import StoreKit
import UIKit

/// One plan as the App Store sells it to this person: their price in their
/// currency, and the store's own line about it.
nonisolated struct StoreOffer: Equatable, Sendable, Identifiable {
  /// The product's identifier.
  var id: String
  var price: String
  var detail: String

  /// The cloud's plans and their products, in our order (rhobear-builds `cloud/src/billing/store-plans.mjs`).
  static let products = ["ai.rhobear.openrho.lite", "ai.rhobear.openrho.pro", "ai.rhobear.openrho.max"]

  /// The plan's name, the same in every language.
  var name: String {
    switch id {
    case Self.products[0]: "Lite"
    case Self.products[1]: "Pro"
    default: "Max"
    }
  }
}

nonisolated enum StoreAnswer: Equatable, Sendable {
  /// Paid; the transaction to hand in.
  case bought(String)
  /// Waiting for someone's approval or the bank.
  case pending
  case cancelled
  case failed
}

/// The phone's own store. Nothing here opens a plan: only the cloud does, after asking Apple itself.
nonisolated struct StorePlansClient: Sendable {
  /// Whether this build sells plans at all.
  var isOn: Bool
  /// The plans on sale, in our order; empty when the store sells none here, nil when it didn't answer.
  var offers: @Sendable () async -> [StoreOffer]?
  /// The transactions of our plans this Apple Account has now.
  var owned: @Sendable () async -> [String]
  /// Opens the store's sheet for a product, tied to the account's token, and waits for its answer.
  var buy: @Sendable (_ product: String, _ accountToken: UUID) async -> StoreAnswer
  /// The cloud has it, or it is over: the store may stop reminding us.
  var finish: @Sendable (_ transactionID: String) async -> Void
  /// "Restore Purchases": asks the App Store again, which may ask for the password.
  var restore: @Sendable () async -> Void
}

nonisolated extension StorePlansClient: DependencyKey {
  #if STORE_PLANS
  private static let isBuiltIn = true
  #else
  private static let isBuiltIn = false
  #endif

  static let liveValue = Self(
    isOn: isBuiltIn,
    offers: {
      guard let found = try? await Product.products(for: StoreOffer.products) else { return nil }
      return StoreOffer.products.compactMap { id in
        found.first { $0.id == id }.map { StoreOffer(id: id, price: $0.displayPrice, detail: $0.description) }
      }
    },
    owned: {
      var ids: [String] = []
      for await result in Transaction.currentEntitlements {
        if case let .verified(transaction) = result, StoreOffer.products.contains(transaction.productID) {
          ids.append(String(transaction.id))
        }
      }
      return ids
    },
    buy: { id, token in await purchase(id, token) },
    finish: { id in
      for await result in Transaction.unfinished {
        if case let .verified(transaction) = result, String(transaction.id) == id { await transaction.finish() }
      }
    },
    restore: { try? await AppStore.sync() }
  )

  /// Sells nothing unless a test says so.
  static let testValue = Self(
    isOn: false, offers: { [] }, owned: { [] }, buy: { _, _ in .failed }, finish: { _ in }, restore: {}
  )

  @MainActor private static func purchase(_ id: String, _ token: UUID) async -> StoreAnswer {
    let scenes = UIApplication.shared.connectedScenes
    guard let product = try? await Product.products(for: [id]).first,
          let scene = scenes.first(where: { $0.activationState == .foregroundActive })
    else { return .failed }
    do {
      switch try await product.purchase(confirmIn: scene, options: [.appAccountToken(token)]) {
      case let .success(.verified(transaction)): return .bought(String(transaction.id))
      case .success(.unverified): return .failed
      case .pending: return .pending
      case .userCancelled: return .cancelled
      @unknown default: return .failed
      }
    } catch {
      return .failed
    }
  }
}

nonisolated extension DependencyValues {
  var storePlans: StorePlansClient {
    get { self[StorePlansClient.self] }
    set { self[StorePlansClient.self] = newValue }
  }
}
