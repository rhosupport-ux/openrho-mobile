// OpenRho origin: new file for OpenRho's first Google Play version.
package ai.opencode.core.features

import ai.opencode.core.BuildConfig

/**
 * What a Google Play version can leave out, for everyone: voice calls. The first ones did, because Google's
 * reviewers couldn't use calls. Now they are in; building with `OC_FIRST_PLAY_RELEASE=true` turns them off again.
 */
object LaunchFeatures {
    /** The build switch. Only tests set it. */
    @Volatile var isFirstPlayRelease: Boolean = BuildConfig.FIRST_PLAY_RELEASE

    val voiceCalls: Boolean get() = !isFirstPlayRelease
}
