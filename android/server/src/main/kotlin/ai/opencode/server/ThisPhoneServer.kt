package ai.opencode.server

/** The address no network reaches: the phone itself, standing in the server list. `:local` answers for it. */
const val THIS_PHONE_URL: String = "phone://local"

/** The phone itself, as one more server in the list. Nothing sent to it leaves the phone. */
val OpenCodeServer.isThisPhone: Boolean get() = url == THIS_PHONE_URL
