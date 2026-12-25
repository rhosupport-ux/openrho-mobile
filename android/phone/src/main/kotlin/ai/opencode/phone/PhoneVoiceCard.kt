package ai.opencode.phone

/** The voices that speak on the phone itself. The list is `shared/local-voice.json`, and a test keeps the two equal. */
val PhoneModelCard.Companion.voices: List<PhoneModelCard> get() = listOf(alba)

private val alba: PhoneModelCard = listOf(
    PhoneModelFile(
        path = "lm_flow.int8.onnx",
        bytes = 9_962_530,
        sha256 = "8d627d235c44a597da908e1085ebe241cbbe358964c502c5a5063d18851a5529",
    ),
    PhoneModelFile(
        path = "lm_main.int8.onnx",
        bytes = 76_341_079,
        sha256 = "bfc0c7e7e3d72864fa3bb2ee499f62f21ddc1474b885f5f3ca570f8be73e787e",
    ),
    PhoneModelFile(
        path = "encoder.onnx",
        bytes = 72_713_165,
        sha256 = "e8f2f6d301ffb96e398b138a7dc6d3038622d236044636b73d920bab85890260",
    ),
    PhoneModelFile(
        path = "decoder.int8.onnx",
        bytes = 22_693_618,
        sha256 = "12b0857402d31aead94df19d6783b4350d1f740e811f3a3202c70ad89ae11eea",
    ),
    PhoneModelFile(
        path = "text_conditioner.onnx",
        bytes = 16_388_343,
        sha256 = "0b84e837d7bfaf2c896627b03e3f080320309f37f4fc7df7698c644f7ba5e6b1",
    ),
    PhoneModelFile(
        path = "vocab.json",
        bytes = 69_478,
        sha256 = "6fb646346cf931016f70c4921aab0900ce7a304b893cb02135c74e294abfea01",
    ),
    PhoneModelFile(
        path = "token_scores.json",
        bytes = 123_616,
        sha256 = "5be2f278caf9b9800741f0fd82bff677f4943ec764c356f907213434b622d958",
    ),
    PhoneModelFile(
        path = "alba.wav",
        bytes = 958_542,
        sha256 = "46264e83cb99115c3d210260e029117566d9c64f20266d10daa78107759ede3e",
        repo = "kyutai/tts-voices",
        commit = "323332d33f997de8394f24a193e1a76df720e01a",
        from = "alba-mackenna/casual.wav",
    ),
).let { files ->
    PhoneModelCard(
        name = "Alba",
        maker = "Kyutai",
        country = "France",
        licence = "CC-BY-4.0",
        repo = "csukuangfj2/sherpa-onnx-pocket-tts-int8-2026-01-26",
        commit = "4145e1e8ec6c81dc73a28641c6ab031ab57ea5b3",
        file = "lm_main.int8.onnx",
        bytes = files.sumOf { it.bytes },
        sha256 = PhoneModelCard.sha256(files),
        usesTools = false,
        files = files,
    )
}
