package com.jongseowon.frameeditor.model

/** The drag coordinate system uses actual rendered widths and the current scroll offset. */
class MainTimelineDragLayout(val widths: List<Float>, private val spacing: Float) {
    val starts = buildList {
        var offset = 0f
        widths.forEach { add(offset); offset += it + spacing }
    }
    private val centers = widths.indices.map { starts[it] + widths[it]/2 }

    fun target(source: Int, center: Float): Int {
        if (source !in centers.indices) return source
        var low = 0
        var high = centers.size
        while (low < high) {
            val middle = (low + high) ushr 1
            if (centers[middle] < center) low = middle+1 else high = middle
        }
        // Crossing another clip's center, not our own, changes its insertion slot.
        val candidate = if (center > centers[source]) low-1 else low
        return candidate.coerceIn(centers.indices)
    }

    fun neighborOffset(source: Int, target: Int, index: Int): Float = when {
        source < target && index in source+1..target -> -(widths[source]+spacing)
        source > target && index in target until source -> widths[source]+spacing
        else -> 0f
    }

    fun visibleIndices(from: Float, to: Float): IntRange {
        if (widths.isEmpty() || from >= to) return IntRange.EMPTY
        var low = 0
        var high = widths.size
        while (low < high) {
            val mid = (low+high) ushr 1
            if (starts[mid]+widths[mid] <= from) low = mid+1 else high = mid
        }
        val first = low
        high = widths.size
        while (low < high) {
            val mid = (low+high) ushr 1
            if (starts[mid] < to) low = mid+1 else high = mid
        }
        return first until low
    }

    companion object {
        fun edgeScroll(x: Float, width: Float, density: Float, seconds: Float): Float {
            if (width <= 0 || density <= 0 || seconds <= 0) return 0f
            val edge = minOf(64*density,width/3)
            val force = when {
                x < edge -> -((edge-x)/edge).coerceIn(0f,1f)
                x > width-edge -> ((x-width+edge)/edge).coerceIn(0f,1f)
                else -> return 0f
            }
            return force*(180+1020*kotlin.math.abs(force))*density*seconds
        }
    }
}
