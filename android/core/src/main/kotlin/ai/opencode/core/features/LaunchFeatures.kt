// OpenRho origin: new file for OpenRho's first Google Play version.
package ai.opencode.core.features

import ai.opencode.core.BuildConfig

/**
 * What the Google Play version leaves out, for everyone: voice calls. Google asks that its reviewers can
 * use every feature, and they can't use calls yet. The code stays; one build switch
 * (`OC_FIRST_PLAY_RELEASE=true`, set in android-release.yml) turns them off, and the update that drops it
 * brings them back.
 */
object LaunchFeatures {
    /** The build switch. Only tests set it. */
    @Volatile var isFirstPlayRelease: Boolean = BuildConfig.FIRST_PLAY_RELEASE

    val voiceCalls: Boolean get() = !isFirstPlayRelease
}
