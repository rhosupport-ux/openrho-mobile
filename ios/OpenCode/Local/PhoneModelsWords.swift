import Foundation
import PhoneLibrary

/// The page's words: one plain sentence for every way a download can fail, the
/// button that answers it, and the sizes as a person reads them. Nothing here
/// says "token", "quantized" or "inference".
nonisolated enum PhoneBytes {
  /// "2.7 GB", or "800 MB" for something small.
  static func text(_ bytes: Int64) -> String {
    let formatter = ByteCountFormatter()
    formatter.countStyle = .file
    formatter.allowedUnits = [.useMB, .useGB]
    formatter.includesUnit = true
    formatter.isAdaptive = true
    return formatter.string(fromByteCount: max(0, bytes))
  }

  /// "2.7 GB": always in gigabytes, as a model's row reads.
  static func gigabytes(_ bytes: Int64) -> String {
    "\(number(bytes)) GB"
  }

  /// "1.2 of 2.7 GB": one unit for both numbers, as the row reads.
  static func progress(done: Int64, of total: Int64) -> String {
    "\(number(done)) of \(gigabytes(total))"
  }

  private static func number(_ bytes: Int64) -> String {
    let value = Double(max(0, bytes)) / 1_000_000_000
    return value.formatted(.number.precision(.fractionLength(1)))
  }
}

/// What a failed download's button does, so the sentence and the button never
/// drift apart.
nonisolated enum PhoneFailureAction: Equatable, Sendable {
  case tryAgain
  case useMobileData
  /// Hugging Face's page for the model, where the person accepts the maker's terms.
  case openPage(repo: String)
  /// Take the row away, and whatever part of the file came with it.
  case remove
}

nonisolated extension PhoneModelFailure {
  /// What happened and what to do, in words a grandparent understands. Named
  /// apart from `PhoneLibrary`'s own `words`, which the page does not show.
  var pageWords: String {
    switch self {
    case let .noSpace(needed, free):
      "This needs \(PhoneBytes.text(needed)) and the iPhone has \(PhoneBytes.text(free)) free. "
        + "Free some space, then try again."
    case .needsWiFi:
      "Downloads wait for Wi-Fi. Turn Wi-Fi on, or say yes to mobile data."
    case .offline:
      "The iPhone isn’t on the internet right now. Check Wi-Fi or mobile data, then try again."
    case .gated:
      "Hugging Face wants an account that accepted the maker’s terms before it hands this file over. "
        + "Open the model’s page and accept them, then try again."
    case .gone:
      "The maker took this file down. Nothing was saved. Remove it from the list."
    case .wrongFile:
      "The file didn’t match its fingerprint, so it was thrown away. Nothing was kept. Try again."
    case let .other(message):
      message
    }
  }

  /// The button under the sentence: it does what the sentence asks for.
  var action: PhoneFailureAction {
    switch self {
    case .noSpace, .offline, .wrongFile, .other:
      .tryAgain
    case .needsWiFi:
      .useMobileData
    case let .gated(repo):
      .openPage(repo: repo)
    case .gone:
      .remove
    }
  }

  var actionTitle: String {
    switch action {
    case .tryAgain: "Try Again"
    case .useMobileData: "Use Mobile Data"
    case .openPage: "Open the Page"
    case .remove: "Remove"
    }
  }

  /// The log's name for a failure: the case only, never the message or a path.
  var logName: String {
    switch self {
    case .noSpace: "noSpace"
    case .needsWiFi: "needsWiFi"
    case .offline: "offline"
    case .gated: "gated"
    case .gone: "gone"
    case .wrongFile: "wrongFile"
    case .other: "other"
    }
  }
}

nonisolated extension PhoneModelVerdict {
  /// The group a model stands under on the page.
  var title: String {
    switch self {
    case .well: "Runs well here"
    case .slowly: "Runs, but slowly"
    case .no: "Too big for this iPhone"
    }
  }

  /// The same verdict, short enough for a search result's row.
  var shortTitle: String {
    switch self {
    case .well: "Runs well"
    case .slowly: "Runs, but slowly"
    case .no: "Too big"
    }
  }
}

nonisolated extension PhoneSearchFailure {
  var words: String {
    switch self {
    case .offline:
      "Search needs the internet. Check Wi-Fi or mobile data, then try again."
    case .wrongKey:
      "Hugging Face didn’t accept the key saved on this iPhone. Paste a new one below."
    case let .other(message):
      message
    }
  }
}

nonisolated extension PhoneKeyCheck {
  var words: String {
    switch self {
    case .works:
      "Hugging Face accepts this key."
    case .wrongKey:
      "Hugging Face didn’t accept that key. Check it on the page, then paste it again."
    case .noKey:
      "No key is saved yet. Paste your key below."
    case .offline:
      "The iPhone isn’t on the internet, so the key can’t be checked now. Try again when it is."
    case let .other(message):
      message
    }
  }
}
