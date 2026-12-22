// OpenRho origin: new test support for OpenRho's first Google Play version.
package ai.opencode.core.testing

import ai.opencode.core.features.LaunchFeatures

/** Runs [block] as the first Google Play version, without voice calls and RHOBEAR sign-in. */
inline fun <R> asFirstPlayRelease(block: () -> R): R {
    val before = LaunchFeatures.isFirstPlayRelease
    LaunchFeatures.isFirstPlayRelease = true
    try {
        return block()
    } finally {
        LaunchFeatures.isFirstPlayRelease = before
    }
}
