import ComposableArchitecture
import SwiftUI

/// The two thumbs under a reply, each filled once it is given.
struct ReplyVoteButtons: View {
  let entryID: String
  let onVote: (AnswerVote) -> Void
  @Shared(.answerVotes) private var votes

  var body: some View {
    let given = votes[String(entryID.trimmingPrefix("reply-end-"))]
    ForEach(AnswerVote.allCases, id: \.self) { vote in
      let label = vote == .up ? "Good Answer" : "Bad Answer"
      let symbol = (vote == .up ? "hand.thumbsup" : "hand.thumbsdown") + (given == vote ? ".fill" : "")
      Button { onVote(vote) } label: {
        Image(systemName: symbol)
          .font(.subheadline)
          .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
          .foregroundStyle(.secondary)
          .frame(width: 44)
          .rowHitTarget(top: TranscriptMetrics.flowHalf, bottom: ReplyCopyGlyph.targetBottom, leading: 0)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(label)
      .accessibilityAddTraits(given == vote ? .isSelected : [])
      .accessibilityShowsLargeContentViewer { Label(label, systemImage: symbol) }
      .accessibilityIdentifier("reply-vote-\(vote.rawValue)")
    }
  }
}
