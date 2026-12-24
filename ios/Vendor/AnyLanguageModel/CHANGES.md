# Our copy of AnyLanguageModel

huggingface/AnyLanguageModel 1.5.2 (commit ff05295), Apache-2.0, `LICENSE` unchanged. Three changes:

1. `Sources/AnyLanguageModel/Models/LlamaLanguageModel.swift`, `formatPrompt`, two lines: an answer in the history begins with the same assistant prefill it was written after. Without it the history differs from what the engine holds, and a model that can't step back (Qwen3.5) reads the whole chat again with every message. Measured with Qwen3.5 4B, message 6 of a chat, 1,150 tokens: first word after 13.5 s before, 0.4 s after (same Linux machine).
2. `Package.swift`: llama.swift comes from `../llama.swift` (its engine file also has a simulator part).
3. The tests are left out.

A new version: copy it over, put these changes back, then run `phone-bench big long`: "of these known" must be close to "in".
