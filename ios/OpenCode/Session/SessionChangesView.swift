import SwiftUI

/// What the last job changed, the calm way: a list of files, closed; tap one for its lines.
struct SessionChangesView: View {
  let server: OpenCodeServer
  let sessionID: String
  @Environment(\.dismiss) private var dismiss
  @State private var files: [OpenCodeFileChange]?
  @State private var failed = false
  @State private var opened: Set<String> = []

  var body: some View {
    NavigationStack {
      Group {
        if let files, !files.isEmpty {
          List(files) { file in row(file) }
            .listStyle(.plain)
        } else if files != nil {
          ContentUnavailableView("Nothing changed", systemImage: "checkmark", description: Text("The last job changed no files."))
        } else if failed {
          ContentUnavailableView {
            Label("Couldn’t Load Changes", systemImage: "exclamationmark.triangle")
          } actions: {
            Button("Try Again") { Task { await load() } }
              .buttonStyle(RhoButtonStyle())
          }
        } else {
          ProgressView()
        }
      }
      .navigationTitle("Changes")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
      .task { await load() }
      .refreshable { await load() }
    }
  }

  private func load() async {
    failed = false
    do {
      files = try await OpenCodeClient.requestFileChanges(server, sessionID: sessionID)
    } catch {
      failed = true
    }
  }

  private func row(_ file: OpenCodeFileChange) -> some View {
    let expanded = opened.contains(file.id)
    return VStack(alignment: .leading, spacing: 6) {
      Button {
        if expanded { opened.remove(file.id) } else { opened.insert(file.id) }
      } label: {
        HStack(spacing: 8) {
          VStack(alignment: .leading, spacing: 2) {
            Text(file.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            if !file.folder.isEmpty {
              Text(file.folder).font(.caption).foregroundStyle(ThemePalette.secondaryText).lineLimit(1).truncationMode(.head)
            }
          }
          Spacer(minLength: 6)
          if file.status != "modified" {
            Text(file.status == "added" ? "New" : "Deleted").font(.caption).foregroundStyle(ThemePalette.secondaryText)
          }
          QuietCounts(changed: (file.additions, file.deletions))
          Image(systemName: expanded ? "chevron.down" : "chevron.right")
            .font(.caption)
            .foregroundStyle(ThemePalette.tertiaryText)
        }
        .frame(minHeight: 44)
        .contentShape(.rect)
      }
      .buttonStyle(.plain)
      .accessibilityValue(expanded ? "Expanded" : "Collapsed")
      if expanded {
        let lines = StepLine.patchLines(file.patch)
        if lines.isEmpty {
          Text("No lines to show.").font(.footnote).foregroundStyle(ThemePalette.secondaryText)
        } else {
          ChangeLines(changes: lines)
        }
      }
    }
  }
}
