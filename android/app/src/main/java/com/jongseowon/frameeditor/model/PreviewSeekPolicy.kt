package com.jongseowon.frameeditor.model

import kotlin.math.roundToLong

/** One pending target; never queue every finger movement or re-seek the same frame. */
internal class PreviewSeekQueue {
    private var pending: Long? = null
    val hasPending: Boolean get() = pending != null
    fun offer(positionMs: Long) { pending = positionMs.coerceAtLeast(0) }
    fun clear() { pending = null }
    fun take(): Long? = pending.also { pending = null }
}

internal object PreviewSeekPolicy {
    /** Keep the logical cursor at the end, but request a decodable frame before EOS. */
    fun framePosition(time: Double, duration: Double): Long {
        if (!duration.isFinite() || duration <= 0.0) return 0
        val end = (duration * 1000).roundToLong().coerceAtLeast(1)
        val target = ((if (time.isFinite()) time else 0.0).coerceIn(0.0, duration) * 1000).roundToLong()
        return target.coerceIn(0L, (end - 1).coerceAtLeast(0))
    }
    // A sub-millisecond project boundary must not round back into the preceding clip.
    fun clipFramePosition(time: Double, duration: Double, clipStart: Double): Long {
        val position=framePosition(time,duration)
        if(!clipStart.isFinite() || !duration.isFinite() || duration<=0)return position
        val first=kotlin.math.ceil(clipStart*1000-1e-7).toLong()
        val last=((duration*1000).roundToLong()-1).coerceAtLeast(0L)
        return maxOf(position,first).coerceIn(0L,last)
    }
    fun playStart(time: Double, lower: Double, upper: Double): Double =
        if (!time.isFinite() || time < lower || time >= upper - minOf(.02, (upper-lower)/2)) lower else time
    fun shouldRestart(cursor:Double,duration:Double,ended:Boolean):Boolean =
        ended || (duration.isFinite() && duration>0 && cursor.isFinite() && cursor>=duration-minOf(.05,duration/2))
    fun needsSeek(current: Long, target: Long) = kotlin.math.abs(current-target) > 2L
}

/** Bounded recovery even when the decoder reports READY but its clock is frozen. */
internal class PreviewProgressWatch(private val timeoutMs:Long=12_000) {
    private var anchor:Long?=null
    private var since=0L
    private var recovered=false
    enum class Action { NONE, RETRY, FAIL }
    fun reset(){anchor=null;since=0;recovered=false}
    fun observe(now:Long,position:Long):Action {
        val previous=anchor
        if(previous==null){anchor=position;since=now;return Action.NONE}
        if(kotlin.math.abs(position-previous)>=250){
            anchor=position;since=now;recovered=false;return Action.NONE
        }
        if(now-since<timeoutMs)return Action.NONE
        since=now;anchor=position
        if(recovered)return Action.FAIL
        recovered=true
        return Action.RETRY
    }
}
