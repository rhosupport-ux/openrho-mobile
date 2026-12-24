import ComposableArchitecture
import Foundation

/// A picture in the message box while a call is on goes with the next spoken request, as it would with a
/// typed one: the session's agent sees it. The voice model does not, and is told so.
extension VoiceFeature.State {
  var waitingPictures: [OpenCodeOutgoingAttachment] {
    pictures.filter { !picturesOnTheirWay.contains($0.id) }
  }

  /// The pictures the next request carries: a second one said meanwhile doesn't carry them again.
  mutating func takePictures() -> [OpenCodeOutgoingAttachment] {
    let taken = waitingPictures
    picturesOnTheirWay.formUnion(taken.map(\.id))
    return taken
  }
}

extension VoiceFeature {
  func reducePicturesChanged(_ state: inout State, to pictures: [OpenCodeOutgoingAttachment]) -> Effect<Action> {
    let told = state.waitingPictures.count
    state.pictures = pictures
    state.picturesOnTheirWay.formIntersection(pictures.map(\.id))
    return state.waitingPictures.count == told ? .none : updateAttachedInstructions(state)
  }

  /// Sent, they leave the message box; refused, they wait there for the next request.
  func reducePicturesSettled(_ state: inout State, _ ids: Set<UUID>, sent: Bool) -> Effect<Action> {
    state.picturesOnTheirWay.subtract(ids)
    guard sent else { return .none }
    state.pictures.removeAll { ids.contains($0.id) }
    return .merge(.send(.delegate(.picturesSent(ids))), updateAttachedInstructions(state))
  }
}

nonisolated extension VoiceInstructions {
  /// What the voice model hears of the pictures in the message box.
  static func pictures(_ count: Int) -> String {
    let them = count == 1 ? "it" : "them"
    return "The user put \(count == 1 ? "a picture" : "\(count) pictures") in the message box to talk about. You can't see \(them), the session can: \(count == 1 ? "it goes" : "they go") along with the next request you delegate. Delegate whatever they ask about \(them), and never guess what \(count == 1 ? "it shows" : "they show")."
  }
}
