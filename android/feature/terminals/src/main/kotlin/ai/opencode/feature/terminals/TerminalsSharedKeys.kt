// OpenRho origin: new file.
package ai.opencode.feature.terminals

import ai.opencode.core.sharing.SharedKey

object TerminalsSharedKeys {
    /** When the phone's lock last opened this page. In memory: a new start of the app asks again. */
    val openedAt = SharedKey.inMemory<Long?>("terminals-opened-at", null)

    /** Off: the phone's own lock is enough, and it is not asked for again here. */
    val asksForLock = SharedKey.appStorage("terminals-ask-for-lock", true)

    /** How large the letters in a terminal are; a pinch sets it. */
    val letterSize = SharedKey.appStorage("terminal-letter-size", 12)

    /** Private keys the person brought for a machine, by its ID; the others use the phone's own. */
    val givenKeys = SharedKey.keychain<Map<String, String>>("terminals-given-keys", emptyMap())

    val ownMachines = SharedKey.appStorage<List<OwnMachine>>("own-machines", emptyList())
}
