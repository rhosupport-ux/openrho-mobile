// Generated from motion/tokens.json. Do not edit.
package ai.opencode.core.motion

import androidx.compose.animation.core.*
import kotlin.math.sqrt

object HouseMotion {
    const val durationFill = 70
    const val durationInstant = 100
    const val durationQuick = 140
    const val durationEnter = 180
    const val durationBase = 240
    const val durationPop = 400
    const val durationSweep = 1200
    const val durationGlow = 1300
    const val durationFall = 1600
    const val durationHold = 2600
    const val durationSway = 4000
    const val staggerDigit = 40
    const val staggerItem = 35
    const val staggerWord = 30
    const val staggerLine = 60
    const val blurS = 2
    const val blurM = 4
    const val blurL = 8
    const val blurXl = 12
    const val distanceNudge = 4
    const val distanceRise = 10
    const val distanceShake = 10
    val easeOut = CubicBezierEasing(0.2f, 0f, 0f, 1f)
    val easeIn = CubicBezierEasing(0.4f, 0f, 1f, 1f)
    val easeInout = CubicBezierEasing(0.4f, 0f, 0.2f, 1f)
    val easeGravity = CubicBezierEasing(0.333f, 0f, 0.667f, 0.333f)
    fun <T> springBouncy(): SpringSpec<T> = spring(stiffness = 330f, dampingRatio = 18f / (2f * sqrt(1f * 330f)))
    fun <T> springSoft(): SpringSpec<T> = spring(stiffness = 216f, dampingRatio = 20.6f / (2f * sqrt(1f * 216f)))
    const val reducedDuration = 100
    fun <T> swap(enter: Boolean, reduced: Boolean): FiniteAnimationSpec<T> = tween(durationMillis = if (reduced) reducedDuration else if (enter) durationInstant else durationQuick, easing = if (reduced) easeInout else if (enter) easeOut else easeIn)
}
