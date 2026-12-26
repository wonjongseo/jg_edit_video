package com.jongseowon.frameeditor.media

import com.jongseowon.frameeditor.model.TextOverlay
import java.util.TreeSet

/** Export owns an immutable overlay snapshot. Sweep time boundaries once during
 * sequential rendering, preserving original stacking order and [start,end).
 * A backward seek rebuilds the sweep; an unchanged active set is reused. */
internal class OverlayFrameIndex(private val items: List<TextOverlay>) {
    private data class Event(val time: Double, val index: Int, val start: Boolean)
    private val fallback = items.any { !it.start.isFinite() || !it.end.isFinite() }
    private val events = if (fallback) emptyList() else items.flatMapIndexed { index, item ->
        if (item.end <= item.start) emptyList()
        else listOf(Event(item.start, index, true), Event(item.end, index, false))
    }.sortedBy { it.time }
    private val active = TreeSet<Int>()
    private var next = 0
    private var lastTime = Double.NEGATIVE_INFINITY
    private var current: List<TextOverlay> = emptyList()

    fun at(time: Double): List<TextOverlay> {
        if (fallback || !time.isFinite()) return items.filter { !(time < it.start || time >= it.end) }
        var changed = false
        if (time < lastTime) {
            changed = active.isNotEmpty()
            active.clear()
            next = 0
        }
        while (next < events.size && events[next].time <= time) {
            val e = events[next++]
            changed = (if (e.start) active.add(e.index) else active.remove(e.index)) || changed
        }
        lastTime = time
        if (changed) current = active.map { items[it] }
        return current
    }
}
