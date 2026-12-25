# `OpenCode/Local`: the iPhone as one more computer

## What lives here

- `PhoneModelsTypes.swift`: the page's own types (an offer, a file, a details, the phone's space, Apple's model, the link, the key check). The library's types (`PhoneModelCard`, `PhoneModelVerdict`, `PhoneModelState`, `PhoneModelFailure`, `PhoneModelHit`) come from `PhoneLibrary`; never copy them here.
- `PhoneModelsClient.swift`: the one seam the page talks to, and `previewValue`.
- `PhoneModelsLive.swift`: `liveValue`. One `PhoneLibrary` and one `PhoneLibraryLiveSession` for the app, made on first use; the catalog (`PhoneModelCard.picked` plus the found cards we keep), the states, the found cards in `found.json`, the key only for a gated repo, and the app delegate's background handover.
- `PhoneModelsFeature.swift`: Settings › Models on this iPhone, its state, actions and tests' seam.
- `PhoneModelsView.swift`: the page, its rows, the mobile data and delete questions, the Hugging Face search, the files sheet where each file says how it would run and has a Download, and the gated model's key field.
- `PhoneModelsWords.swift`: the page's words, one sentence for every failure and the button that answers it.
- `PhoneConnectorBook.swift`: the connectors the phone's own models may use: the file, the tools that are on (eight at most), and the live reach through `PhoneConnectors`. `PhoneConnectorsFeature.swift` and `PhoneConnectorsView.swift` are its page. The computer's connectors are another page and another list.
- `PhoneMailSorter.swift`, `PhoneMailCheck.swift`, `PhoneMailFeature.swift`, `PhoneMailView.swift`: Mail on this iPhone. The mailbox is read and the mails are kept by the package’s `PhoneMail` (tested on Linux too: it needs no engine); here are the model that sorts, the looks iOS allows, the notice and the page.
- `SignInReturn.swift`: the address on the iPhone a connector's sign-in page comes back to. The sheet is the app's `WebSignInClient`.
- `HandOver.swift`: "Continue on" a computer: a copy of the chat through `POST /api/experimental/session/import`.

## Invariants & traps

- A connector's tool runs only for a model in `PhoneModelCard.picked` with `usesTools`, and asks each time until the person says "always" in that chat. Any change of tools takes every "always" back: it was said to a name, and the name can be another tool's.
- Mail is only read: `MailReader` has no command that changes a mailbox (`EXAMINE`, `BODY.PEEK`), and it never gets one. The model that reads a mail has no tools. The notice shows the mail’s own sender and subject, never the model’s line.
- The words that ask the model (`MailJudge`) were measured. Change one only with a new measurement.
- One model in memory at a time: the mail’s model waits while a chat answers, and leaves when a chat begins. In the background it runs on the processor; if iOS ends the app for it once, later looks only count.
- A sign-in page opens only from the connectors page, never in the middle of an answer. In a chat a connector that needs one says so.

- The files and the downloads belong to `PhoneLibrary`. The page never touches a file or the network; it asks `PhoneModelsClient` and draws the answer.
- The models folder, the library and the one downloader belong to `ThisPhone`; `PhoneModelsLive` borrows them. The shared group `group.ai.rhobear.models` does not exist yet; when it does, `ThisPhone.models` is where the folder moves.
- `PhoneLibrary.load` and `resume` return only when the whole model is there and checked (minutes to hours). `PhoneModelsLive` starts them in a task that outlives the page and answers nil at once, so the page's promise "nil means it started" stays true; failures arrive as states. The one exception is `.other("Another app is getting this model.")`, which the library throws without recording a state: `PhoneModelsLive` publishes that one itself.
- `PhoneLibrary.states()` names the cards it was told about and those on disk. A found card that never began to load is in neither, so `PhoneModelsLive` asks `path(card)` and `state(card)` for every card first, then follows the stream.
- A found model's card is kept in `found.json` from the tap on, with whether it is gated; deleting a found model that is not in `PhoneModelCard.picked` takes its card away.
- The Hugging Face key lives in the Keychain through `@Shared(.huggingFaceAPIKey)`, the app's existing helper. Never write a second key store. `PhoneModelSearch.search` and `files` send no key; only `load(token:)` and `resume(token:)` carry it, and only for a repo known to be gated (a search hit's `isGated`, a kept found card, or a 401 from the details).
- The model in use is `ThisPhone.inUse`, changed only through `ThisPhone.use`, which also lets go of the loaded model. Deleting that model clears it.
- `PhoneModelFailure` has no wrong-key case: a wrong key is `PhoneKeyCheck.wrongKey`, so the other worker's switches keep compiling. `keyCheck` asks `https://huggingface.co/api/whoami-v2` with the saved key; 401 is `wrongKey`.
- `PhoneModelFile.verdict` comes from `PhoneModelFit` and the phone's memory, the same rule as every card. The files sheet puts a file that runs well first and marks it "Fits this iPhone"; a file too big for this iPhone has no Download.
- Copy is plain words a grandparent understands: no "token", "quantized" or "inference", and no em dashes.
- A download waits for Wi-Fi. On mobile data it asks once with the size, and only the person's yes starts it.
- Delete asks once and says how much space comes back.
- The app delegate hands iOS's `handleEventsForBackgroundURLSession` to the live session for `PhoneLibraryLiveSession.wifiIdentifier` and `.anyIdentifier` only, and the completion handler runs on the main thread. Only one live session may exist per identifier: never make a second `PhoneLibraryLiveSession` in the app.
