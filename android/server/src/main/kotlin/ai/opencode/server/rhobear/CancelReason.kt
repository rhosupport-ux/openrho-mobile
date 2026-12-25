// OpenRho origin: new file, iOS `CancelReason`.
package ai.opencode.server.rhobear

/** Why somebody cancels, in the cloud's own words for it. */
enum class CancelReason(val code: String) {
    Costs("costs"),
    Unused("unused"),
    Missing("missing"),
    Broken("broken"),
    Once("once"),
}
