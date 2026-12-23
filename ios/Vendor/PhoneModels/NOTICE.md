# What this package carries from others

- **Silero VAD 6.2.1**, `Sources/PhoneTurns/silero-vad.mlmodelc`: MIT, © Silero Team (github.com/snakers4/silero-vad). Core ML file by FluidInference, MIT (huggingface.co/FluidInference/silero-vad-coreml, commit b419383, `silero-vad-unified-256ms-v6.2.1.mlmodelc`, unchanged).
- AnyLanguageModel 1.5.2 (Apache-2.0), our changed copy in `../AnyLanguageModel`, see its `CHANGES.md`; llama.swift 3.2.0 (MIT) in `../llama.swift` with llama.cpp b13368 (MIT). The MCP Swift SDK (Apache-2.0, older parts MIT) comes as a package.
- **Test voice**, `Tests/PhoneModelsTests/Fixtures/voice.wav`: John F. Kennedy, 1961, public domain; the file from whisper.cpp (MIT) v1.9.6 `samples/jfk.wav`. Not in any app.
