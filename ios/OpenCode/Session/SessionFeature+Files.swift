import ComposableArchitecture
import Foundation

extension SessionFeature {
  /// Files in the `…` menu: the session's own folder, read on the phone,
  /// and the file it hands back to the message.
  func reduceFilesPage(_ state: inout State, _ action: Action, _ passes: inout Bool) -> Effect<Action> {
    switch action {
    case .filesPageTapped:
      guard let session = state.session else { return .none }
      state.filesPage = FilesPageFeature.State(server: state.server, root: session.directory)
      state.activePicker = .files
      return .none

    case let .filesPage(.presented(.delegate(.addToMessage(file)))):
      state.activePicker = nil
      return addFileMention(file, &state)

    case .filesPage:
      return .none

    default:
      passes = true
      return .none
    }
  }
}
