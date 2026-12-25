package ai.opencode.localvoice

/**
 * One loaded thing for as long as anyone holds it: loading a voice takes seconds, so a reading or a talk takes it when
 * it opens and gives it back when it closes.
 */
class Kept<T : AutoCloseable>(private val load: () -> T) {
    private var value: T? = null
    private var holders = 0

    /** Loads on the first call, so not on the main thread. */
    @Synchronized
    fun open(): T {
        val loaded = value ?: load().also { value = it }
        holders++
        return loaded
    }

    @Synchronized
    fun close() {
        if (holders == 0) return
        if (--holders > 0) return
        value?.close()
        value = null
    }
}
