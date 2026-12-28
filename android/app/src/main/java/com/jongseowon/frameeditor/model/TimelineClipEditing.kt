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
    else if(clip.isImage) {
        val end=source.coerceIn(clip.start+.05,clip.start+3600.0*clip.timeMap.rateAt(clip.end))
        clip.copy(end=end,sourceDuration=maxOf(clip.sourceDuration,end))
    } else clip.copy(end=source.coerceIn(clip.start+.05,maxOf(clip.end,clip.sourceDuration)))
}

internal fun fitTimelineZoom(viewportPx:Float, pixelsPerSecond:Float, duration:Double):Float =
    if(viewportPx<=0f || pixelsPerSecond<=0f || duration<=0 || !duration.isFinite()) 1f
    else (viewportPx/(pixelsPerSecond*duration)).toFloat().coerceIn(.05f,16f)

/** One canonical deletion plan for every toolbar and the new preview graph. */
internal data class MainClipRemoval(val project: EditProject, val nextId: String, val time: Double)
internal fun removeMainClip(project: EditProject, id: String): MainClipRemoval? {
    val index = project.clips.indexOfFirst { it.id == id }
    if (index < 0 || project.clips.size <= 1) return null
    val clips = project.clips.filterNot { it.id == id }.toMutableList()
    // A transition must not be transferred to an unrelated new neighbour.
    if (index > 0) {
        val previous = clips[index - 1]
        clips[index - 1] = previous.copy(appearance = previous.appearance.copy(
            transition = "none", transitionTarget = null, transitionBefore = null, transitionAfter = null))
    }
    val next = clips[minOf(index, clips.lastIndex)]
    val time = clips.takeWhile { it.id != next.id }.sumOf(EditClip::duration)
    return MainClipRemoval(project.copy(clips = clips), next.id, time)
}
