package com.jongseowon.frameeditor.model

import kotlin.math.abs

/** Frame-tolerant selection in displayed project time, even for variable-rate media. */
internal fun nearestWorkspaceKey(times: List<Double>, cursor: Double, frameSeconds: Double = 1.0 / 30.0): Double? =
    times.filter { it.isFinite() }.minByOrNull { abs(it-cursor) }?.takeIf { abs(it-cursor) <= frameSeconds/2 + 0.000001 }

/** Trim one edge without changing the source, identity or other clip settings. */
internal fun trimTimelineEdge(clip: EditClip, leading: Boolean, delta: Double): EditClip {
    if(!delta.isFinite() || abs(delta)<0.000001 || clip.end<=clip.start) return clip
    val minimum=minOf(.05,clip.end-clip.start)
    val local=(if(leading)0.0 else clip.duration)+delta
    val source=when {
        local<0 -> clip.start+local*clip.timeMap.rateAt(clip.start)
        local>clip.duration -> clip.end+(local-clip.duration)*clip.timeMap.rateAt(clip.end)
        else -> clip.timeMap.sourceAt(local)
    }
    return if(leading) clip.copy(start=source.coerceIn(0.0,clip.end-minimum))
    else if(clip.isImage) {
        val end=source.coerceIn(clip.start+minimum,clip.start+3600.0*clip.timeMap.rateAt(clip.end))
        clip.copy(end=end,sourceDuration=maxOf(clip.sourceDuration,end))
    } else clip.copy(end=source.coerceIn(clip.start+minimum,maxOf(clip.end,clip.sourceDuration)))
}

/** Main-track clips ripple; the immutable original media limits are the snap targets. */
internal fun mainTrimSnapAnchors(clip:EditClip,leading:Boolean):List<Double> =
    if(leading)listOf(-clip.start/clip.timeMap.rateAt(clip.start))
    else if(clip.isImage)emptyList()
    else listOf((clip.sourceDuration-clip.end)/clip.timeMap.rateAt(clip.end))

internal fun EditProject.mainTrimBoundaries():List<Double> = buildList {
    var cursor=0.0;add(cursor)
    clips.forEach{cursor+=it.duration;add(cursor)}
}

/** Feasible edge coordinates in project time; preserve the other edge and the original source. */
internal fun EditProject.layerTrimLimits(id:String,leading:Boolean):ClosedFloatingPointRange<Double>? {
    if(trackState(id).locked||trackState(id).hidden)return null
    val lane=editorLanes().firstOrNull{l->l.entries.any{it.id==id}}?:return null
    val entry=lane.entries.first{it.id==id}
    val minimum=minOf(.05,entry.end-entry.start)
    if(minimum<=0)return null
    var low=if(leading)0.0 else entry.start+minimum
    var high=if(leading)entry.end-minimum else duration
    // Do not overlap the other items on the same lane.
    if(leading)low=maxOf(low,lane.entries.filter{it.id!=id&&it.end<=entry.start+1e-7}.maxOfOrNull{it.end}?:0.0)
    else high=minOf(high,lane.entries.filter{it.id!=id&&it.start>=entry.end-1e-7}.minOfOrNull{it.start}?:duration)
    audio.firstOrNull{it.id==id}?.let { a ->
        if(a.originalClipId!=null)return null
        if(leading)low=maxOf(low,a.start-a.sourceStart/a.playbackSpeed)
        else high=minOf(high,a.end+(a.sourceDuration-a.sourceEnd)/a.playbackSpeed)
    }
    videoLayers.firstOrNull{it.id==id}?.let { v ->
        val c=v.clip
        if(leading)low=maxOf(low,v.start-c.start/c.timeMap.rateAt(c.start))
        else if(!c.isImage)high=minOf(high,v.end+(c.sourceDuration-c.end)/c.timeMap.rateAt(c.end))
    }
    return if(low<=high)low..high else null
}
internal fun canonicalTrimEdge(edge:Double,anchors:List<Double>):Double =
    anchors.filter { it.isFinite() }.minByOrNull { abs(it-edge) }?.takeIf { abs(it-edge)<1e-6 } ?: edge

internal fun trimAnchors(values:List<Double>,limits:ClosedFloatingPointRange<Double>):List<Double> =
    values.filter{it.isFinite()&&it in limits}.distinct().sorted()

internal fun EditProject.trimLayerTimelineEdge(id:String,leading:Boolean,target:Double):EditProject {
    if(!target.isFinite())return this
    val limits=layerTrimLimits(id,leading)?:return this
    val edge=target.coerceIn(limits)
    overlays.firstOrNull{it.id==id}?.let { o ->
        val updated=if(leading)o.copy(start=edge)else o.copy(end=edge)
        return copy(overlays=overlays.map{if(it.id==id)updated else it})
    }
    audio.firstOrNull{it.id==id}?.let { a ->
        val updated=if(leading)a.copy(start=edge,sourceStart=(a.sourceStart+(edge-a.start)*a.playbackSpeed).coerceIn(0.0,a.sourceEnd))
            else a.copy(sourceEnd=(a.sourceEnd+(edge-a.end)*a.playbackSpeed).coerceIn(a.sourceStart,a.sourceDuration))
        return copy(audio=audio.map{if(it.id==id)updated else it})
    }
    videoLayers.firstOrNull{it.id==id}?.let { v ->
        val old=if(leading)v.start else v.end
        val clip=trimTimelineEdge(v.clip,leading,edge-old)
        val updated=v.copy(clip=clip,start=if(leading)v.end-clip.duration else v.start)
        return copy(videoLayers=videoLayers.map{if(it.id==id)updated else it})
    }
    return this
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
