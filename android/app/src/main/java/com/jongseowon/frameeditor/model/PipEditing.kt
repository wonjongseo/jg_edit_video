package com.jongseowon.frameeditor.model

import java.util.UUID

/** 분할/복제는 원본 파일을 복사하거나 수정하지 않고 시간과 레이어의 정체성만 갱신한다. */
internal fun EditProject.splitPip(id:String,time:Double):Pair<EditProject,String>?{
    val layer=videoLayers.firstOrNull{it.id==id}?:return null
    if(trackState(id).locked||trackState(id).hidden||!time.isFinite()||time<=layer.start+.05||time>=minOf(layer.end,duration)-.05)return null
    val clip=layer.clip;val source=clip.timeMap.sourceAt(time-layer.start)
    if(source<=clip.start||source>=clip.end)return null
    val left=layer.copy(clip=clip.copy(end=source,appearance=clip.appearance.copy(animationOut="none",fadeOut=0.0)))
    val right=layer.copy(id=UUID.randomUUID().toString(),start=time,clip=clip.copy(id=UUID.randomUUID().toString(),start=source,appearance=clip.appearance.copy(animationIn="none",fadeIn=0.0)))
    val frozen=freezeTracks();val row=frozen.assignments[id]
    val next=copy(videoLayers=videoLayers.flatMap{if(it.id==id)listOf(left,right)else listOf(it)},
        tracks=if(row==null)frozen else frozen.copy(assignments=frozen.assignments+(right.id to row)))
    return if(permitsTrackEdit(next))next to right.id else null
}
internal fun EditProject.duplicatePip(id:String):Pair<EditProject,String>?{
    val layer=videoLayers.firstOrNull{it.id==id}?:return null
    if(trackState(id).locked||trackState(id).hidden)return null
    val duplicate=layer.copy(id=UUID.randomUUID().toString(),clip=layer.clip.copy(id=UUID.randomUUID().toString()))
    val next=copy(videoLayers=videoLayers+duplicate,tracks=freezeTracks())
    return if(permitsTrackEdit(next))next to duplicate.id else null
}
