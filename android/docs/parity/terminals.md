# Parity: terminals

Modules: `:feature:terminals`, `:server` (`terminals/`). iOS folder: `OpenCode/Terminals/`. Written for both phones at once, so neither is a port.
The shell is a finished library, unmodified: termlib (ConnectBot, Apache-2.0) here, SwiftTerm (MIT) on the iPhone.

| iOS file | Kotlin file(s) | Status | Notes |
| --- | --- | --- | --- |
| `TerminalsClient.swift` | `server/.../terminals/TerminalsClient.kt` | done | The same routes, places and refusals. The iPhone's stream hands each event to `hear` and waits for it; here it is a flow. |
| `TerminalConnection.swift` | `server/.../terminals/TerminalConnection.kt` | done | One line per open terminal: reconnects by place, types each number once. |
| `TerminalsFeature.swift` | `feature/terminals/.../TerminalsFeature.kt` | done | Computers, tiles, the phone's lock once an hour, swipes. |
| `TerminalsView.swift` | `feature/terminals/.../TerminalsView.kt` | done | The list. |
| `ShellView.swift` | `feature/terminals/.../ShellView.kt`, `ShellSession.kt` | done | The iPhone uses SwiftTerm's own key row and goes back with a swipe from the left edge (said once); here the row is ours, because termlib has none, and Back is the system's. Another device's size: here the letters shrink to show all of it, on the iPhone the lines are cut at the edge until somebody types. |
| `SystemAction.swift`, `OpenTerminalIntent` | `SystemAction.kt`, `TerminalShortcut.kt` | done | A notification ("a terminal needs you") and a Home Screen icon open one terminal, always through the lock, without changing the computer in use. Here the icon is a pinned shortcut from holding a tile; on the iPhone the Shortcuts app makes it from Open Terminal. |
| `Ssh/OwnMachine.swift`, `Ssh/OwnMachineViews.swift` | `OwnMachines.kt`, `OwnMachineViews.kt` | done | A computer without OpenRho, by ssh: address and user, then a yes to its fingerprint, then one line to paste for the phone's key, or a private key the person has (`GivenKey`, `SshKey.kt`: no passphrase; the iPhone's library takes Ed25519 and ECDSA, not RSA). Never a password. Another fingerprint than the trusted one is a hard stop. A server bought with the RHOBEAR account stands there by itself: the account names it with its fingerprints and puts the phone's key on it. |
| `Ssh/PhoneKey.swift` | `terminal/.../PhoneKey.kt` | done | P-256, made by the Secure Enclave or the Android Keystore, never given out. |
| `Ssh/SshLine.swift` | `terminal/.../SshShell.kt` | done | One connection for a machine's terminals. Apple's swift-nio-ssh (Apache-2.0) and ConnectBot's cbssh (Apache-2.0), unmodified. |
| `Ssh/SshScripts.swift`, `Ssh/SshTerminals.swift` | `SshTerminals.kt` | done | The same scripts for the machine's tmux on both: its windows are the tiles, a view is a tmux session of its own that goes when it is left. Without tmux a plain shell, which ends with the line; the page says so. |

## Tests

`TerminalsClientTests`, `TerminalConnectionTests`, `TerminalsFeatureTests` and `OwnMachineTests` have the same cases on both phones. `RealEngineTests.kt` runs only against a real computer (its address in the environment).
