package com.jongseowon.frameeditor.model

import kotlin.math.max
import kotlin.math.min

/** The ruler, video and every overlay use this one project-time coordinate space. */
data class TimelineViewport(val duration: Double, val pps: Double, val width: Double, val playhead: Double) {
    init { require(duration.isFinite() && duration >= 0 && pps.isFinite() && pps > 0 && width.isFinite() && width > 0 && playhead.isFinite()) }
    val origin = width / 2 - playhead.coerceIn(0.0,duration) * pps
    fun xAt(time: Double) = origin + time * pps
    fun timeAt(x: Double) = ((x-origin)/pps).coerceIn(0.0,duration)
    fun slice(start: Double, end: Double) = clipSlice(xAt(start),(end-start)*pps,width)
    data class Slice(val left:Double,val width:Double,val from:Double,val to:Double)
    companion object {
        fun clipSlice(left:Double,span:Double,viewportWidth:Double): Slice? {
            if(!left.isFinite() || !span.isFinite() || span<=0 || viewportWidth<=0) return null
            val a=max(0.0,left);val b=min(viewportWidth,left+span)
            if(b<=a) return null
            return Slice(a,b-a,((a-left)/span).coerceIn(0.0,1.0),((b-left)/span).coerceIn(0.0,1.0))
        }
        fun tickInterval(pps:Double,density:Double):Double =
            listOf(.5,1.0,2.0,5.0,10.0,15.0,30.0,60.0,120.0,300.0,600.0,1800.0,3600.0)
                .firstOrNull { it*pps>=62*density } ?: 3600.0
    }
}

internal enum class TimelineGestureIntent { PENDING, PAN, VERTICAL, HOLD, PINCH }
internal fun timelineGestureIntent(dx:Float,dy:Float,slop:Float,elapsed:Long,holdTimeout:Long,canHold:Boolean):TimelineGestureIntent {
    if(kotlin.math.max(kotlin.math.abs(dx),kotlin.math.abs(dy))<=slop)return TimelineGestureIntent.PENDING
    if(canHold && elapsed>=holdTimeout)return TimelineGestureIntent.HOLD
    return if(kotlin.math.abs(dx)>kotlin.math.abs(dy))TimelineGestureIntent.PAN else TimelineGestureIntent.VERTICAL
}

/** Reuse nonoverlapping slots of the same kind, without changing persisted composition order. */
internal data class TimelineInterval<T>(val value:T,val start:Double,val end:Double)
internal fun <T> packTimelineRows(items:List<TimelineInterval<T>>):List<List<TimelineInterval<T>>> {
    val rows=mutableListOf<MutableList<TimelineInterval<T>>>()
    for(item in items.filter{it.end>it.start}.sortedBy{it.start}){
        val row=rows.firstOrNull{it.last().end<=item.start}?:mutableListOf<TimelineInterval<T>>().also{rows.add(it)}
        row.add(item)
    }
    return rows
}
