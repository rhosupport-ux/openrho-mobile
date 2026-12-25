import Foundation

/// What a computer's `/api/info` says about how it is doing. The field is
/// new: a computer that doesn't send it has none, and one that sends it with
/// `cpu.busy` left out is about to answer again.
nonisolated struct OpenCodeServerHealth: Equatable, Sendable {
  struct CPU: Equatable, Sendable {
    var cores: Int?
    /// 0 to 1; absent on the first ask and after a minute of silence.
    var busy: Double?
  }

  struct Space: Equatable, Sendable {
    /// Bytes; nil when the computer doesn't say.
    var total: Int64?
    var free: Int64?
  }

  var cpu: CPU?
  var memory: Space?
  /// The disk OpenRho's data is on.
  var disk: Space?
}

/// The address that answered a computer's health probe, and what it said.
nonisolated struct OpenCodeAtWorkInfo: Equatable, Sendable {
  var server: OpenCodeServer
  var health: OpenCodeServerHealth?
}
