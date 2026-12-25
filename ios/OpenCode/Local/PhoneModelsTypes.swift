// The page's own types. The library's types (the card, the verdict, the state,
// the failure, the hit) come from `PhoneLibrary` and are not repeated here.
import Foundation
import PhoneLibrary

/// One card as the page shows it: the card itself, how it runs on this iPhone,
/// and the one plain line that says what it is good for.
///
/// `PhoneModelCard` is the library's type and stays as it is; the verdict and
/// the line live here so a card is never changed to carry them.
nonisolated struct PhoneModelOffer: Equatable, Sendable, Identifiable {
  var id: String { card.id }
  var card: PhoneModelCard
  var verdict: PhoneModelVerdict
  /// "Writes and checks code on the phone." One plain line, no jargon.
  var purpose: String
  /// True when the person found this model on Hugging Face and we keep its card
  /// beside the models: deleting it takes the card away too.
  var isFound: Bool
  /// A voice reads aloud; it answers no chat. Only a voice is a model of several files.
  var isVoice: Bool { card.files?.isEmpty == false }

  init(card: PhoneModelCard, verdict: PhoneModelVerdict, purpose: String, isFound: Bool = false) {
    self.card = card
    self.verdict = verdict
    self.purpose = purpose
    self.isFound = isFound
  }
}

/// One file of a model on Hugging Face, with the size the person pays in space.
nonisolated struct PhoneFoundFile: Equatable, Sendable, Identifiable {
  var id: String { name }
  var name: String
  var bytes: Int64
  /// "Q4_K_M", "BF16": how the file was packed. Nil when the maker does not say.
  var shape: String?
  /// The check value the website gives for this file, lower case hex. Empty
  /// when the website does not give one.
  var sha256: String
  /// How this file would run on this iPhone.
  var verdict: PhoneModelVerdict

  init(
    name: String,
    bytes: Int64,
    shape: String? = nil,
    sha256: String = "",
    verdict: PhoneModelVerdict
  ) {
    self.name = name
    self.bytes = bytes
    self.shape = shape
    self.sha256 = sha256
    self.verdict = verdict
  }
}

/// What a search hit opens into: the files it comes as, and who made it.
nonisolated struct PhoneModelDetails: Equatable, Sendable {
  var repo: String
  /// The fixed version the files were listed at. Never "main".
  var commit: String
  var isGated: Bool
  var files: [PhoneFoundFile]
  /// The licence the maker gives, when the page names one.
  var licence: String?
  /// What the model is good for, in one plain line, when the page says it.
  var purpose: String?

  init(
    repo: String,
    commit: String,
    isGated: Bool,
    files: [PhoneFoundFile],
    licence: String? = nil,
    purpose: String? = nil
  ) {
    self.repo = repo
    self.commit = commit
    self.isGated = isGated
    self.files = files
    self.licence = licence
    self.purpose = purpose
  }

  /// The files as the sheet shows them: one that runs well first, then one that
  /// runs slowly, then the ones too big, smaller first within each group.
  var filesInOrder: [PhoneFoundFile] {
    files.sorted { left, right in
      if left.verdict.rank != right.verdict.rank { return left.verdict.rank < right.verdict.rank }
      if left.bytes != right.bytes { return left.bytes < right.bytes }
      return left.name < right.name
    }
  }
}

nonisolated extension PhoneModelVerdict {
  /// The order the page puts files in: one that runs well first, then slowly,
  /// then too big.
  var rank: Int {
    switch self {
    case .well: 0
    case .slowly: 1
    case .no: 2
    }
  }
}

/// The iPhone's own space on disk, in bytes.
nonisolated struct PhoneSpace: Equatable, Sendable {
  var freeBytes: Int64
  var totalBytes: Int64

  init(freeBytes: Int64, totalBytes: Int64) {
    self.freeBytes = freeBytes
    self.totalBytes = totalBytes
  }

  /// Space already taken by everything on the iPhone, models included.
  var usedBytes: Int64 { max(0, totalBytes - freeBytes) }
}

/// Apple's own model, which the iPhone answers with and nobody downloads.
nonisolated struct AppleOnDeviceModel: Equatable, Sendable {
  /// "Apple Intelligence".
  var name: String
  /// True once the iPhone has it turned on and its files are there.
  var isReady: Bool

  init(name: String, isReady: Bool) {
    self.name = name
    self.isReady = isReady
  }
}

/// How the iPhone reaches the internet right now.
nonisolated enum PhoneLink: String, Equatable, Sendable {
  case wifi, mobile, offline
}

/// One search result, with what this iPhone makes of it.
nonisolated struct PhoneModelSearchHit: Equatable, Sendable, Identifiable {
  var id: String { hit.repo }
  var hit: PhoneModelHit
  /// How it would run here. Nil while the page has not worked it out.
  var verdict: PhoneModelVerdict?
  /// The model's name as the maker writes it, when the search knows it.
  var title: String?

  init(hit: PhoneModelHit, verdict: PhoneModelVerdict? = nil, title: String? = nil) {
    self.hit = hit
    self.verdict = verdict
    self.title = title
  }
}

/// Why a search came back with nothing it could show.
nonisolated enum PhoneSearchFailure: Error, Equatable, Sendable {
  case offline
  /// Hugging Face refused the key saved on this iPhone.
  case wrongKey
  case other(String)
}

/// What Hugging Face says about the key saved on this iPhone.
nonisolated enum PhoneKeyCheck: Equatable, Sendable {
  case works
  /// Hugging Face refused the key.
  case wrongKey
  /// No key is saved.
  case noKey
  case offline
  case other(String)
}

/// The page's Hugging Face address: one place, so the row and the details sheet agree.
nonisolated enum PhoneModelLink {
  static func page(for repo: String) -> URL? {
    URL(string: "https://huggingface.co/\(repo)")
  }
}
