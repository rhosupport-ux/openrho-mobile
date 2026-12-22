// OpenRho origin: new file for OpenRho's first Google Play version.
package ai.opencode.core.features

import ai.opencode.core.BuildConfig

/**
 * What the first Google Play version leaves out, for everyone: voice calls and RHOBEAR sign-in. Google
 * asks that its reviewers can use every feature, and they can't use these two yet. The code stays; one build
 * switch (`OC_FIRST_PLAY_RELEASE=true`, set in android-release.yml) turns both off, and the update
 * that drops it brings both back.
 */
object LaunchFeatures {
    /** The build switch. Only tests set it. */
    @Volatile var isFirstPlayRelease: Boolean = BuildConfig.FIRST_PLAY_RELEASE

    val voiceCalls: Boolean get() = !isFirstPlayRelease
    val rhobearSignIn: Boolean get() = !isFirstPlayRelease
}
