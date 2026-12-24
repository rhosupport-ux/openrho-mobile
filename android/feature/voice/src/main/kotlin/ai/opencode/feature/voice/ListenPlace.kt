// OpenRho: where a reading is, for the play bar.
package ai.opencode.feature.voice

/**
 * Where a reading is in its [pieces], counted in letters: a phone's voice says how long a reply takes
 * only by reading it. Seconds are letters at the pace this voice reads.
 */
class ListenPlace(private val pieces: List<String>) {
    private val total = pieces.sumOf(String::length)

    /** The piece being read, and the letter of the word in it. */
    var piece = 0
        private set
    var letter = 0
        private set

    private var letters = 0
    private var millis = 0L

    val isOver: Boolean get() = piece == pieces.size
    val progress: Float get() = if (total == 0) 1f else (before(piece) + letter).toFloat() / total

    private fun before(at: Int) = pieces.take(at).sumOf(String::length)

    fun reach(piece: Int, letter: Int) {
        this.piece = piece
        this.letter = letter
    }

    /** What is left of [at] from where the reading stands: all of it, or from its letter. */
    fun rest(at: Int): String {
        val text = pieces[at]
        val from = if (at == piece) letter.coerceIn(0, text.length) else 0
        return text.substring(from)
    }

    /** A sentence read from [from] to its end in [took] ms at [speed]: how fast this voice reads. */
    fun measure(piece: Int, from: Int, took: Long, speed: Float) {
        letters += pieces[piece].length - from
        millis += (took * speed).toLong()
    }

    /** Letters in a second at normal speed: what was heard, once there is enough of it. */
    private val pace: Float get() = if (millis < 3_000) USUAL_PACE else letters * 1_000f / millis

    /** [seconds] of listening on or back, to the start of a word; past the end it is over. */
    fun move(seconds: Int, speed: Float) {
        var left = (before(piece) + letter + seconds * pace * speed).toInt().coerceAtLeast(0)
        val at = pieces.indexOfFirst { text -> (left < text.length).also { if (!it) left -= text.length } }
        if (at < 0) return reach(pieces.size, 0)
        reach(at, pieces[at].lastIndexOf(' ', left) + 1)
    }

    companion object {
        val speeds = listOf(1f, 1.25f, 1.5f, 2f)
        private const val USUAL_PACE = 15f

        fun faster(speed: Float): Float = speeds.firstOrNull { it > speed } ?: speeds.first()
    }
}
