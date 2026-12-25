// Origin: anomalyco/opencode-mobile @ 350bbfe (MIT, © 2026 Anomaly), modified for OpenRho.
// The change record lives in provenance/ios.json.
import SwiftUI

/// Server Flow: a glass pill right above the composer while the session's
/// server isn't connected. It says what's happening, and its tap retries
/// (or pairs again, for a sign-in the server refused).
struct ServerConnectionPill: View {
  let notice: ServerConnectionNotice
  let onAction: (ServerConnectionNotice.Action) -> Void

  private var tint: Color {
    switch notice.kind {
    case .reconnecting, .away: .secondary
    case .failed: ThemePalette.stopped
    case .signInFailed: ThemePalette.waiting
    }
  }

  var body: some View {
    Button { onAction(notice.primary) } label: {
      HStack(spacing: 10) {
        if notice.kind == .reconnecting {
          ProgressView()
            .controlSize(.small)
            .frame(width: 18)
            .accessibilityHidden(true)
        } else {
          Image(systemName: notice.systemImage)
            .font(.subheadline)
            .foregroundStyle(tint)
            .frame(width: 18)
            .accessibilityHidden(true)
        }
        VStack(alignment: .leading, spacing: 1) {
          Text(notice.title)
            .font(.subheadline.weight(.medium))
            // The sentence that says why must be read whole.
            .lineLimit(2)
          if let detail = notice.detail {
            Text(detail)
              .font(.caption)
              .foregroundStyle(.secondary)
              .lineLimit(1)
          }
        }
        if let action = notice.action {
          Spacer(minLength: 8)
          Text(action)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.tint)
        }
      }
      .padding(.horizontal, 16)
      .padding(.vertical, 8)
      .frame(minHeight: 44)
      .openCodeGlass(in: .capsule, interactive: true)
      .openCodeTapTarget()
    }
    .buttonStyle(.plain)
    .contextMenu {
      if notice.primary == .pairAgain {
        Button("Edit Server…", systemImage: "pencil") { onAction(.editServer) }
      }
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel(notice.title)
    .accessibilityValue(notice.detail ?? "")
    .accessibilityHint(notice.action.map { "Double-tap to \($0.lowercased())" } ?? "")
    .accessibilityActions {
      if notice.primary == .pairAgain {
        Button("Edit Server…") { onAction(.editServer) }
      }
    }
    .accessibilityIdentifier("server-connection-pill")
  }
}
