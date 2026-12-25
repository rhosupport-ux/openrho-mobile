package ai.opencode.localvoice

/**
 * The engine makes all of a piece before any of it can be heard, so it gets one sentence at a time, and a long first
 * sentence up to its first pause: the first words start while the rest is still being made.
 */
internal fun pieces(text: String): List<String> {
    val sentences = text.trim().split(Regex("""(?<=[.!?…])\s+""")).filter { it.isNotBlank() }
    val first = sentences.firstOrNull() ?: return emptyList()
    if (first.length <= LONG) return sentences
    val pause = Regex("""[,;:—]\s+""").findAll(first).firstOrNull { it.range.first >= SHORT } ?: return sentences
    val head = first.substring(0, pause.range.first + 1)
    return listOf(head, first.substring(pause.range.last + 1)) + sentences.drop(1)
}

/** A first sentence longer than this is worth cutting. */
private const val LONG = 40

/** A pause sooner than this leaves a scrap that sounds broken on its own. */
private const val SHORT = 12

internal fun pace(samples: Int, rate: Int, nanos: Long): Float? =
    if (samples == 0 || nanos <= 0) null else (samples.toFloat() / rate) / (nanos / 1e9f)
