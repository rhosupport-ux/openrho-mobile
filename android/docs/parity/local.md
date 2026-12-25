# Local: this phone as one more computer

iOS folder `OpenCode/Local/`, Android modules `:engine` and `:local`. The iPhone runs a model inside the app
(Metal); Android starts the llama.cpp project's own server program beside the app and talks to it on the
phone's loopback address, so a model that runs out of memory never takes the app with it.

| iOS | Android | Status |
| --- | --- | --- |
| `Local/LocalServer.swift` | `local/…/LocalServer.kt` | done |
| `Local/OpenCodeClient+Local.swift` | `local/…/OpenCodeClientLocal.kt` | done |
| `Vendor/PhoneModels/Sources/PhoneModels/` | `engine/…/PhoneEngine.kt`, `PhoneChat.kt`, `PhoneTool.kt` | done; no Apple model |
| `Local/HandOver.swift` | `local/…/HandOver.kt` | partial: the row in the chat’s menu |
| `Local/ThisPhone.swift` | | todo |
| `Local/PhoneModels*.swift`, `Vendor/PhoneModels/Sources/PhoneLibrary/` | | todo |
| `Local/PhoneConnectors*.swift`, `Vendor/PhoneModels/Sources/PhoneConnectors/` | `local/…/PhoneConnector.kt`, `PhoneConnectorBook.kt`, `PhoneConnectorSignIn.kt`, `SignInReturn.kt` | done: the MCP SDK, the keychain and the MCP authorization spec; see phone.md |
