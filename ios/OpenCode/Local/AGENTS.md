# `OpenCode/Local`: the iPhone as one more computer

## What lives here

- `PhoneLibraryAPI.swift`: the surface both sides keep. The six types at the top are the other worker's wire types and stay exactly as they are; anything the page needs is added beside them.
- `PhoneModelsClient.swift`: the one seam the page talks to. `liveValue` is stubbed with a TODO until `PhoneLibrary` is joined; `previewValue` has believable data.
- `PhoneModelsFeature.swift`: Settings › Models on this iPhone, its state, actions and tests' seam.
- `PhoneModelsView.swift`: the page, its rows, the mobile data and delete questions, the Hugging Face search and the gated model's key field.
- `PhoneModelsWords.swift`: the page's words, one sentence for every failure and the button that answers it.

## Invariants & traps

- The files and the downloads belong to `PhoneLibrary`. The page never touches a file or the network; it asks `PhoneModelsClient` and draws the answer.
- The Hugging Face key lives in the Keychain through `@Shared(.huggingFaceAPIKey)`, the app's existing helper. Never write a second key store.
- `PhoneModelFailure` has no wrong-key case: a wrong key is `PhoneKeyCheck.wrongKey`, so the other worker's switches keep compiling.
- Copy is plain words a grandparent understands: no "token", "quantized" or "inference", and no em dashes.
- A download waits for Wi-Fi. On mobile data it asks once with the size, and only the person's yes starts it.
- Delete asks once and says how much space comes back.
