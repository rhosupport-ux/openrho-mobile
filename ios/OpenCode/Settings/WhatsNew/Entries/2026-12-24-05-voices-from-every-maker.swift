nonisolated extension WhatsNewShipped {
  static let voicesFromEveryMaker: WhatsNewEntry = WhatsNewEntry(
    id: "voices-from-every-maker", day: "2026-12-24", title: "Voices from Every Maker",
    symbol: "waveform.and.person.filled", tint: .purple,
    summary: "The Voice page lists every maker your computer has a key for, to read answers to you and to write down what you say.",
    details: [
      "A maker’s key stays on your computer: your phone never sees it.",
      "Play a voice before you pick it.",
      "If a maker doesn’t answer, your phone’s own voice takes over and says so.",
    ],
    example: "Open Settings, Voice, then Speaks, pick a maker, pick a voice, and tap play.",
    destination: .open(.voice)
  )
}
