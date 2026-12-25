package ai.opencode.phone

/**
 * The list we offer, in this order. Checked against the website on 24 Dec 2026.
 * The website writes the same licences in lower case. These rows keep the spelling below.
 */
val pickedPhoneModelCards: List<PhoneModelCard> = listOf(
    PhoneModelCard(
        name = "Qwen3.5 4B",
        maker = "Alibaba",
        country = "China",
        licence = "Apache-2.0",
        repo = "unsloth/Qwen3.5-4B-GGUF",
        commit = "e87f176479d0855a907a41277aca2f8ee7a09523",
        file = "Qwen3.5-4B-Q4_K_M.gguf",
        bytes = 2_740_937_888L,
        sha256 = "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4",
        usesTools = true,
    ),
    PhoneModelCard(
        name = "Ministral 3 3B",
        maker = "Mistral AI",
        country = "France",
        licence = "Apache-2.0",
        repo = "mistralai/Ministral-3-3B-Instruct-2512-GGUF",
        commit = "eb599d408350ea2bb60452cb86be7c7b2fc28227",
        file = "Ministral-3-3B-Instruct-2512-Q4_K_M.gguf",
        bytes = 2_147_023_008L,
        sha256 = "9ed150d4367e68df0ac8e1540f6ddc65b42d0ee26378329d1ecbca60f93fc5f8",
        usesTools = true,
    ),
    PhoneModelCard(
        name = "Gemma 4 E2B",
        maker = "Google",
        country = "United States",
        licence = "Apache-2.0",
        repo = "unsloth/gemma-4-E2B-it-GGUF",
        commit = "0314792d7f1f7e229411f620751375812bb9faf2",
        file = "gemma-4-E2B-it-Q4_K_M.gguf",
        bytes = 3_106_738_272L,
        sha256 = "740185b21d22ceb83a11c3aa62ad5842ef32c70f6096d756bbee85a1e4ec34b8",
        usesTools = true,
    ),
    PhoneModelCard(
        name = "Granite 4.2 3B",
        maker = "IBM",
        country = "United States",
        licence = "Apache-2.0",
        repo = "ibm-granite/granite-4.2-3b-GGUF",
        commit = "c40945d71cd90f249a56985e8155551a9188dc30",
        file = "granite-4.2-3b-Q4_K_M.gguf",
        bytes = 2_244_011_552L,
        sha256 = "e0406663965846ae22a403456eb826ccce5f450840491f71952f18a7cb78e7d5",
        usesTools = false,
    ),
    PhoneModelCard(
        name = "SmolLM3 3B",
        maker = "Hugging Face",
        country = "United States and France",
        licence = "Apache-2.0",
        repo = "ggml-org/SmolLM3-3B-GGUF",
        commit = "4965cb60b150737b68a0408c36aeefb65078f894",
        file = "SmolLM3-Q4_K_M.gguf",
        bytes = 1_915_305_312L,
        sha256 = "8334b850b7bd46238c16b0c550df2138f0889bf433809008cc17a8b05761863e",
        usesTools = false,
    ),
    PhoneModelCard(
        name = "Phi-4 mini",
        maker = "Microsoft",
        country = "United States",
        licence = "MIT",
        repo = "unsloth/Phi-4-mini-instruct-GGUF",
        commit = "78eb92a46fc37e6b524df991ed9aca9bc6aa7b80",
        file = "Phi-4-mini-instruct-Q4_K_M.gguf",
        bytes = 2_491_874_272L,
        sha256 = "88c00229914083cd112853aab84ed51b87bdf6b9ce42f532d8c85c7c63b1730a",
        usesTools = false,
    ),
    PhoneModelCard(
        name = "Qwen3.5 2B",
        maker = "Alibaba",
        country = "China",
        licence = "Apache-2.0",
        repo = "unsloth/Qwen3.5-2B-GGUF",
        commit = "f6d5376be1edb4d416d56da11e5397a961aca8ae",
        file = "Qwen3.5-2B-Q4_K_M.gguf",
        bytes = 1_280_835_840L,
        sha256 = "aaf42c8b7c3cab2bf3d69c355048d4a0ee9973d48f16c731c0520ee914699223",
        usesTools = false,
    ),
    PhoneModelCard(
        name = "Qwen3.5 0.8B",
        maker = "Alibaba",
        country = "China",
        licence = "Apache-2.0",
        repo = "unsloth/Qwen3.5-0.8B-GGUF",
        commit = "6ab461498e2023f6e3c1baea90a8f0fe38ab64d0",
        file = "Qwen3.5-0.8B-Q4_K_M.gguf",
        bytes = 532_517_120L,
        sha256 = "bd258782e35f7f458f8aced1adc053e6e92e89bc735ba3be89d38a06121dc517",
        usesTools = false,
    ),
)

/** The list we offer, as `PhoneModelCard.picked`. */
val PhoneModelCard.Companion.picked: List<PhoneModelCard> get() = pickedPhoneModelCards

/** Will this file run well, slowly, or not at all on a phone with this much memory, in bytes. */
fun PhoneModelCard.verdict(phoneMemory: Long): PhoneModelVerdict =
    PhoneModelFit.verdict(fileBytes = bytes, phoneMemory = phoneMemory)

/** How much memory a model file needs. One function. The numbers are to be replaced by measured ones. */
object PhoneModelFit {
    /** 1.15, as a fraction, so the sum does not drift. */
    const val sizeNumerator: Long = 115

    /** 1.15, as a fraction, so the sum does not drift. */
    const val sizeDenominator: Long = 100

    /** Extra room beside the file. To be replaced by measured ones. */
    const val overheadBytes: Long = 700L * 1024 * 1024

    /** At most this share of the phone's memory: runs well. To be replaced by measured ones. */
    const val wellShare: Double = 0.45

    /** At most this share, and over the well share: runs slowly. To be replaced by measured ones. */
    const val slowlyShare: Double = 0.60

    fun needs(fileBytes: Long): Long =
        (fileBytes * sizeNumerator) / sizeDenominator + overheadBytes

    fun verdict(fileBytes: Long, phoneMemory: Long): PhoneModelVerdict {
        val need = needs(fileBytes)
        if (need.toDouble() <= wellShare * phoneMemory.toDouble()) return PhoneModelVerdict.Well
        if (need.toDouble() <= slowlyShare * phoneMemory.toDouble()) return PhoneModelVerdict.Slowly
        return PhoneModelVerdict.No
    }
}
