import ComposableArchitecture
import Foundation

/// The thumb a person gave an answer. The raw values are the cloud's own (`/v1/models/feedback`).
nonisolated enum AnswerVote: String, CaseIterable, Codable, Sendable {
  case up, down
}

extension SharedKey where Self == BackgroundFileStorageKey<[String: AnswerVote]>.Default {
  /// The thumb under each answer, by the reply's ID. Kept on this phone.
  static var answerVotes: Self {
    Self[BackgroundFileStorageKey(.documentsDirectory.appending(component: "answer-votes.json")), default: [:]]
  }
}

/// What goes with Send under a thumb down. The desktop app writes the same words (`note.ts`).
nonisolated enum AnswerNote {
  /// Only RHOBEAR's own models have a place to hear it.
  static let provider = "rhobear"
  static let reasonLimit = 500
  /// What `/v1/models/feedback` takes in one note, counted as the cloud counts.
  static let limit = 2000

  /// `answer` only when the person switched it on.
  static func text(reason: String, answer: String? = nil) -> String {
    [reason.trimmingCharacters(in: .whitespacesAndNewlines), answer.map { "The answer:\n\($0)" } ?? ""]
      .filter { !$0.isEmpty }.joined(separator: "\n\n")
  }
}
