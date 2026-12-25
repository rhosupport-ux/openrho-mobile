import Sharing

/// Developer Mode: Report a Problem in the chat menu, tuning, and the voice
/// call's own tools. It uploads nothing: a report goes into the person's own
/// chat, and call logs stay on this iPhone. Off by default; while it's on,
/// diagnostics recording stays on too, so reports have a timeline.
nonisolated enum DeveloperMode {
#if APP_STORE
  /// The App Store build has no Developer Mode.
  static var isEnabled: Bool { false }
#else
  static var isEnabled: Bool {
    @Shared(.developerMode) var enabled
    return enabled
  }
#endif
}
