package com.jongseowon.frameeditor.model

import kotlin.math.abs

/** Frame-tolerant selection in displayed project time, even for variable-rate media. */
internal fun nearestWorkspaceKey(times: List<Double>, cursor: Double, frameSeconds: Double = 1.0 / 30.0): Double? =
    times.filter { it.isFinite() }.minByOrNull { abs(it-cursor) }?.takeIf { abs(it-cursor) <= frameSeconds/2 + 0.000001 }

/** Trim one edge without changing the source, identity or other clip settings. */
internal fun trimTimelineEdge(clip: EditClip, leading: Boolean, delta: Double): EditClip {
    if(!delta.isFinite() || abs(delta)<0.000001 || clip.end-clip.start<0.1) return clip
    val local=(if(leading)0.0 else clip.duration)+delta
    val source=when {
        local<0 -> clip.start+local*clip.timeMap.rateAt(clip.start)
        local>clip.duration -> clip.end+(local-clip.duration)*clip.timeMap.rateAt(clip.end)
        else -> clip.timeMap.sourceAt(local)
    }
    return if(leading) clip.copy(start=source.coerceIn(0.0,clip.end-.05))
    else clip.copy(end=source.coerceIn(clip.start+.05,maxOf(clip.end,clip.sourceDuration)))
}

internal fun fitTimelineZoom(viewportPx:Float, pixelsPerSecond:Float, duration:Double):Float =
    if(viewportPx<=0f || pixelsPerSecond<=0f || duration<=0 || !duration.isFinite()) 1f
    else (viewportPx/(pixelsPerSecond*duration)).toFloat().coerceIn(.05f,16f)
