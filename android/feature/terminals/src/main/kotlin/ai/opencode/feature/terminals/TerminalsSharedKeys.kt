// OpenRho origin: new file.
package ai.opencode.feature.terminals

import ai.opencode.core.sharing.SharedKey

object TerminalsSharedKeys {
    /** When the phone's lock last opened this page. In memory: a new start of the app asks again. */
    val openedAt = SharedKey.inMemory<Long?>("terminals-opened-at", null)
}
