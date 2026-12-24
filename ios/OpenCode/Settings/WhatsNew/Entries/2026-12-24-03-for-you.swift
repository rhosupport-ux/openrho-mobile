import Foundation

nonisolated extension WhatsNewShipped {
  static let forYou: WhatsNewEntry = .feature(
    id: "for-you",
    day: "2026-12-24",
    title: "For You",
    symbol: "rectangle.stack",
    tint: .blue,
    summary: "Catch Up is now For You: a session shows you the one thing worth seeing, and asks you the one question it needs.",
    details: [
      "When a session's agent has something worth your time, a finished result to look at or a decision it needs, it puts up a card in that session.",
      "The card shows the words, the picture, the film or the web page itself, and the agent's own pick is marked Recommended.",
      "Tap a choice, or write in your own words at the bottom. Your answer goes to that session as a normal message, and the card goes away by itself.",
      "Later keeps the card for the next time you look. Done puts it away, and Undo brings it back.",
    ],
    example: "Open For You from the session list and answer the first card you see."
  )
}
