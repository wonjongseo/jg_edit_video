package com.jongseowon.frameeditor.model

/** 원본 사진을 다시 쓰지 않고 표시 시간을 변경한다. */
internal fun EditClip.resizedPhoto(seconds:Double):EditClip? {
    if(!isImage||!seconds.isFinite()||seconds !in .1..3600.0)return null
    var low=start;var high=start+seconds*10.1
    repeat(48){
        val mid=(low+high)/2
        if(ClipTimeMap(start,mid,speed,speedCurve).duration<seconds)low=mid else high=mid
    }
    val end=(low+high)/2
    return copy(end=end,sourceDuration=maxOf(sourceDuration,end))
}

internal fun EditProject.withPhotoDuration(id:String,seconds:Double):EditProject? {
    val old=clips.firstOrNull{it.id==id}?:return null
    if(trackState(id).locked||trackState(id).hidden)return null
    if(multicamGroups.any{group->group.cuts.any{it.id==id}})return null
    val updated=old.resizedPhoto(seconds)?:return null
    if(kotlin.math.abs(updated.duration-old.duration)<.000001)return this
    val boundary=(MainClipIndex(clips).start(id)?:return null)+old.duration
    val delta=updated.duration-old.duration
    val states=editorLanes().flatMap{lane->lane.entries.map{it.id to (tracks.states[lane.id]?:TrackState())}}.toMap()
    fun locked(id:String)=states[id]?.locked==true
    val next=copy(clips=clips.map{if(it.id==id)updated else it},
        overlays=overlays.map{item->
            if(item.drawing!=null||item.start<boundary||locked(item.id))item
            else item.copy(start=item.start+delta,end=item.end+delta,keyframes=item.keyframes.map{it.copy(time=it.time+delta)})
        },
        audio=audio.map{if(it.start>=boundary&&!locked(it.id)&&it.originalClipId==null)it.copy(start=it.start+delta)else it},
        videoLayers=videoLayers.map{if(it.start>=boundary&&!locked(it.id))it.copy(start=it.start+delta)else it})
    return next.takeIf{permitsTrackEdit(it)}
}
