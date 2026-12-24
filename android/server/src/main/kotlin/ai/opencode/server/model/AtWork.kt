package ai.opencode.server.model

import ai.opencode.server.OpenCodeServer

/** What a computer's `/api/info` says about how it is doing. Each part is optional. */
data class OpenCodeServerHealth(
    val cpu: Cpu? = null,
    val memory: Space? = null,
    /** The disk OpenRho's data is on. */
    val disk: Space? = null,
) {
    data class Cpu(
        val cores: Int? = null,
        /** 0 to 1; absent on the first ask and after a minute of silence. */
        val busy: Double? = null,
    )

    data class Space(val total: Long? = null, val free: Long? = null)
}

/** The address that answered a computer's health probe, and what it said. */
data class OpenCodeAtWorkInfo(val server: OpenCodeServer, val health: OpenCodeServerHealth? = null)
