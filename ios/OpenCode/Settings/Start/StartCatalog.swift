import Foundation
import UIKit

/// The first start's samples and the catalog's cards: `shared/first-start/start.json`, the same file on both phones.
nonisolated struct StartCatalog: Decodable, Equatable, Sendable {
  struct Job: Decodable, Equatable, Identifiable, Sendable {
    var id: String
    var name: String
    var icon: String
  }

  struct Card: Decodable, Equatable, Identifiable, Sendable {
    var id: String
    var kind: Kind
    var name: String
    var line: String
    var note: String
    var front: Bool?
    var photo: String?
    var icon: String?
    var letter: String?
    var badge: String?
    /// One of our own tools' pages.
    var page: String?

    var initial: String { letter ?? String(name.prefix(1)) }
  }

  enum Kind: String, Decodable, CaseIterable, Sendable { case ours, models, works, skills }

  struct Sample: Decodable, Equatable, Identifiable, Sendable {
    var id: String
    var who: String
    var name: String
    var title: String
    var ask: String
    var short: String?
    var text: String?
    var voice: String?
    var kind: String?
    var seconds: Double?
    var loud: [Int]?
    var files: [String]
    var cover: Int?
    var results: [Found]?

    var coverFile: String? { files.indices.contains(cover ?? 0) ? files[cover ?? 0] : nil }
  }

  struct Found: Decodable, Equatable, Sendable {
    var says: String
    var site: String
    var url: String
  }

  struct Size: Decodable, Equatable, Sendable {
    var memory: Int
    var cores: Int
    var disk: Int
    var cities: Int
  }

  var jobs: [Job]
  var icons: [String: String]
  var cards: [Card]
  var samples: [String: [Sample]]
  var sizes: [Size]

  func samples(of tool: String) -> [Sample] { samples[tool] ?? [] }

  /// The example that fits what the person does; the first one otherwise.
  func fitting(_ tool: String, job: String?) -> Int {
    let who = Self.who(tool, job)
    return samples(of: tool).firstIndex { $0.who == who } ?? 0
  }

  /// Every card, one kind, or a search over names and lines.
  func cards(of kind: Kind?, matching query: String) -> [Card] {
    let words = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if !words.isEmpty { return cards.filter { "\($0.name) \($0.line)".localizedCaseInsensitiveContains(words) } }
    if let kind { return cards.filter { $0.kind == kind } }
    return cards.filter { $0.front == true }
  }

  private static func who(_ tool: String, _ job: String?) -> String? {
    switch job {
    case "student", "teacher": "student"
    case "developer", "maker": "maker"
    case "business": "bakery"
    case "creator": tool == "imagine" ? "storyteller" : "bakery"
    case "games": tool == "imagine" ? "storyteller" : "maker"
    case "designer": "painter"
    default: nil
    }
  }

  static func read(_ data: Data) throws -> Self { try JSONDecoder().decode(Self.self, from: data) }

  /// The app's own copy, read once.
  static let bundled: Self? = url("start.json").flatMap { try? read(Data(contentsOf: $0)) }

  static func url(_ file: String) -> URL? { Bundle.main.url(forResource: file, withExtension: nil) }

  /// One of the start's own pictures, decoded off the main actor.
  @concurrent
  static func picture(_ file: String) async -> UIImage? {
    guard let path = url(file)?.path(percentEncoded: false) else { return nil }
    return await UIImage(contentsOfFile: path)?.byPreparingForDisplay()
  }
}
