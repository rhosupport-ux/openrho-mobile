import Foundation

/// What is asked of a machine's own tmux. Nothing of the machine is changed: a view is a tmux session of its own
/// that goes when it is left. The same as Android's SshTerminals.kt.
nonisolated enum SshScripts {
  /// The attach script's own exit code: the window is not there.
  static let gone = 44
  private static let view = "openrho-view-"
  private static let tab = "\t"
  private static let start = "\u{1e}"
  private static let now = "\u{1d}"
  private static let fields =
    "#{window_id}\(tab)#{session_name}\(tab)#{window_name}\(tab)#{window_index}\(tab)#{pane_current_command}\(tab)#{pane_current_path}\(tab)#{window_bell_flag}\(tab)#{window_activity}\(tab)#{pane_dead}"

  /// tmux may stand where only a login shell looks.
  private static let paths = #"PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/home/linuxbrew/.linuxbrew/bin:$HOME/.local/bin"; "#

  /// Whatever shell the person uses there, these words are for sh.
  static func command(_ script: String) -> String { "sh -c " + quoted(paths + script) }

  static func quoted(_ text: String) -> String { "'" + text.replacing("'", with: #"'\''"#) + "'" }

  static let list =
    #"command -v tmux >/dev/null 2>&1 || { echo missing; exit 0; }; echo ready; "#
    + #"tmux -u list-windows -a -F '\#(fields)' 2>/dev/null | grep -v '\#(tab)\#(view)' | while IFS= read -r w; do printf '\#(start)%s\n' "$w"; "#
    + #"tmux -u capture-pane -p -t "${w%%\#(tab)*}" 2>/dev/null | awk '{ l[NR] = $0; if (NF) n = NR } END { for (i = (n > 8 ? n - 7 : 1); i <= n; i++) print l[i] }'; done; "#
    + #"printf '\#(now)'; date +%s"#

  static let newWindow =
    #"command -v tmux >/dev/null 2>&1 || { echo missing; exit 0; }; echo ready; tmux -u new-session -d -P -F '\#(fields)'"#

  /// `window` is tmux's own id (`@3`), which no other window ever gets. Nil when it is none.
  static func attach(_ window: String, viewer: String, _ size: TerminalSize) -> String? {
    guard window.wholeMatch(of: /@\d+/) != nil else { return nil }
    let own = view + viewer.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(12)
    return #"tmux list-sessions -F '#{session_name} #{session_attached}' 2>/dev/null | while read -r s a; do case "$s $a" in \#(view)*' 0') tmux kill-session -t "=$s";; esac; done; "#
      // A view holds this one window, so it ends with it instead of sliding to the next.
      + #"tmux new-session -d -s \#(own) -x \#(size.cols) -y \#(size.rows) 'sleep 9' 2>/dev/null && tmux set-option -t \#(own) status off >/dev/null && "#
      + #"tmux link-window -k -s '\#(window)' -t "\#(own):$(tmux display-message -p -t \#(own) '#{window_index}')" 2>/dev/null || { tmux kill-session -t \#(own) 2>/dev/null; exit \#(gone); }; "#
      + #"exec tmux -u attach-session -t \#(own) \; set-option destroy-unattached on"#
  }

  /// Nil: something at the door that is no shell.
  static func listing(_ said: String) -> TerminalList? {
    switch said.prefix(while: { !$0.isNewline }) {
    case "ready": TerminalList(tmux: "ready", terminals: terminals(said))
    case "missing": TerminalList(tmux: "missing")
    default: nil
    }
  }

  /// The window `newWindow` made; nil when there is no tmux there.
  static func opened(_ said: String) -> Terminal? {
    let lines = said.split(separator: "\n", omittingEmptySubsequences: false)
    guard lines.first == "ready", lines.count > 1 else { return nil }
    return terminal([lines[1]], at: 0)
  }

  private static func terminals(_ said: String) -> [Terminal] {
    let parts = said.split(separator: Character(now), omittingEmptySubsequences: false)
    let time = parts.count > 1 ? Int64(parts[parts.count - 1].trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0 : 0
    var seen: Set<Substring> = []
    return parts[0].split(separator: Character(start), omittingEmptySubsequences: false).dropFirst()
      .compactMap { terminal($0.split(separator: "\n", omittingEmptySubsequences: false), at: time) }
      // A window that stands in two sessions is one terminal.
      .filter { seen.insert($0.key.suffix(while: { $0 != ":" })).inserted }
  }

  private static func terminal(_ lines: [Substring], at now: Int64) -> Terminal? {
    guard let fields = lines.first?.split(separator: Character(tab), omittingEmptySubsequences: false).map(String.init), fields.count == 9 else { return nil }
    let state: Terminal.State =
      if fields[8] == "1" { .stopped } else if fields[6] == "1" { .needsYou } else if now - (Int64(fields[7]) ?? 0) < 5 { .working } else { .quiet }
    let key = "tmux:\(fields[1]):\(fields[0])"
    return Terminal(
      key: key, id: key, title: fields[2], program: fields[4], folder: fields[5], state: state, lines: lines.dropFirst().map(String.init),
      tmux: .init(session: fields[1], window: fields[2], index: Int(fields[3]))
    )
  }
}

private nonisolated extension String {
  func suffix(while isIn: (Character) -> Bool) -> Substring { self[(lastIndex { !isIn($0) }.map(index(after:)) ?? startIndex)...] }
}
