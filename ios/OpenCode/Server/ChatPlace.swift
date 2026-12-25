import Foundation

/// Where a chat runs, in words: its folder, and the computer while more than
/// one is saved. One reading for the message box, the chat's header and the
/// chat list. Two folders of one name are told apart by `directory`, shown
/// beside it.
nonisolated struct ChatPlace: Equatable, Sendable {
  /// The real path; nil while a new chat has no folder yet.
  var directory: String?
  /// The project's name, when this is the project's own folder.
  var project: String?
  /// Nil with a single computer.
  var computer: String?
  /// The computer says the folder isn't there.
  var isGone = false

  /// `project` only names its own folder: a chat in a copy of it elsewhere (a
  /// worktree) says that folder.
  init(directory: String?, project: OpenCodeProject? = nil, server: OpenCodeServer? = nil, computers: [OpenCodeServer] = [], isGone: Bool = false) {
    self.directory = directory.flatMap { $0.isEmpty ? nil : $0 }
    if let project, project.directory == directory { self.project = project.name }
    if let server, computers.count > 1 { computer = server.friendlyName }
    self.isGone = isGone
  }

  /// The folder alone: a home folder says so instead of the person's login name.
  var folder: String? {
    guard let directory else { return nil }
    if OpenCodeProject.isUserHomeFolder(directory) { return String(localized: "Your home folder") }
    if let project, !project.isEmpty { return project }
    return ServerPath.name(of: directory)
  }

  var title: String {
    guard let folder else { return String(localized: "Choose a folder") }
    if isGone { return String(localized: "This folder is gone. Pick another.") }
    guard let computer else { return folder }
    return String(localized: "\(folder) on \(computer)")
  }
}
