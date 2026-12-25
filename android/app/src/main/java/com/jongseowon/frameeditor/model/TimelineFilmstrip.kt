package com.jongseowon.frameeditor.model

import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.log2
import kotlin.math.pow
import kotlin.math.roundToInt

/** Apple TimelineThumbnailGrid parity: cells are anchored to the whole clip, not the viewport.
 * Coordinates are physical pixels; density converts the 100pt/32-cell policy to dp. */
internal object TimelineFilmstrip {
    data class Cell(val index: Int, val left: Int, val right: Int, val fraction: Double)

    fun visible(sourceDuration: Double, fullWidth: Double, viewportStart: Double,
                viewportWidth: Double, densityViewportWidth: Double, density: Double,
                spacing: Double = 100.0): List<Cell> {
        if (!listOf(sourceDuration, fullWidth, viewportStart, viewportWidth, densityViewportWidth, density, spacing).all { it.isFinite() } ||
            sourceDuration <= 0 || fullWidth <= 0 || viewportWidth <= 0 || density <= 0 || spacing <= 0) return emptyList()
        val lower = viewportStart.coerceIn(0.0, fullWidth)
        val upper = (viewportStart + viewportWidth).coerceIn(0.0, fullWidth)
        if (upper <= lower) return emptyList()
        val desired = maxOf(100 * density, densityViewportWidth / 32)
        val step = 2.0.pow(floor(log2(sourceDuration / fullWidth * desired) + .5)) * (spacing / 100)
        if (!step.isFinite() || step <= 0 || sourceDuration / step >= Int.MAX_VALUE / 2.0) return emptyList()
        val first = floor(lower / fullWidth * sourceDuration / step).toInt().coerceAtLeast(0)
        val last = minOf(ceil(sourceDuration / step).toInt(), ceil(upper / fullWidth * sourceDuration / step).toInt())
        return (first until last).mapNotNull { index ->
            val a = index * step
            val b = minOf(sourceDuration, (index + 1) * step)
            val left = (a / sourceDuration * fullWidth - viewportStart).roundToInt()
            val right = (b / sourceDuration * fullWidth - viewportStart).roundToInt()
            if (right <= left || right <= 0 || left >= viewportWidth) null
            else Cell(index, left, right, (a + (b - a) / 2) / sourceDuration)
        }
    }

    /** File size and known duration are conservative lower bounds; no synchronous header decode. */
    fun spacing(sourceDuration: Double, bytes: Long): Double = when {
        sourceDuration >= 3600 || bytes >= 4L * 1024 * 1024 * 1024 -> 150.0
        sourceDuration >= 1800 || bytes >= 1024L * 1024 * 1024 -> 125.0
        else -> 100.0
    }
}
