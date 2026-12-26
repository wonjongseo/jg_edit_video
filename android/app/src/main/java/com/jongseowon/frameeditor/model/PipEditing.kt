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

/** PIP 배치 키는 내부 영상 크롭/회전과 별개인 합성 좌표이며 원본 시간으로 저장한다. */
internal val pipPlacementChannels=listOf(ClipMotionChannel.X,ClipMotionChannel.Y,ClipMotionChannel.SCALE,ClipMotionChannel.OPACITY)
internal fun VideoLayer.placementAppearance()=ClipAppearance(pose=ClipPose(x=x,y=y,scale=scale,opacity=opacity),keys=placementKeys)
internal fun VideoLayer.placementSource(time:Double)=clip.timeMap.sourceAt((time-start).coerceIn(0.0,clip.duration))
internal fun VideoLayer.placementKeyAt(time:Double):ClipMotionKey?{
    if(!time.isFinite()||time !in start..end||layout!=null)return null
    val local=time-start
    return placementKeys.filter{it.sourceTime in clip.start..clip.end}.minByOrNull{kotlin.math.abs(clip.timeMap.localAt(it.sourceTime)-local)}
        ?.takeIf{kotlin.math.abs(clip.timeMap.localAt(it.sourceTime)-local)<=1.0/60}
}
internal fun VideoLayer.togglePlacementKey(time:Double):VideoLayer{
    if(!time.isFinite()||time !in start..end||layout!=null)return this
    val existing=placementKeyAt(time)
    if(existing!=null)return copy(placementKeys=placementKeys.filterNot{it==existing})
    val source=placementSource(time);val pose=placementAppearance().poseAt(source)
    return copy(placementKeys=(placementKeys+ClipMotionKey(source,pose,channels=pipPlacementChannels.toSet())).sortedBy{it.sourceTime})
}
internal fun VideoLayer.editPlacementKey(time:Double,channel:ClipMotionChannel,value:Float,auto:Boolean):VideoLayer{
    if(layout!=null||!time.isFinite()||time !in start..end||channel !in pipPlacementChannels||!value.isFinite())return this
    val a=placementAppearance()
    val source=placementKeyAt(time)?.sourceTime?:placementSource(time)
    if(!auto&&a.channelKeys(channel).none{kotlin.math.abs(it.sourceTime-source)<=.001})return this
    val safe=when(channel){ClipMotionChannel.X,ClipMotionChannel.Y->value.coerceIn(-1f,2f);ClipMotionChannel.SCALE->value.coerceIn(.1f,3f);else->value.coerceIn(0f,1f)}
    return copy(placementKeys=a.withChannel(source,channel,safe).keys)
}
internal fun VideoLayer.togglePlacementChannel(time:Double,channel:ClipMotionChannel):VideoLayer{
    if(layout!=null||!time.isFinite()||time !in start..end||channel !in pipPlacementChannels)return this
    val source=placementKeyAt(time)?.sourceTime?:placementSource(time)
    val a=placementAppearance()
    return copy(placementKeys=if(a.channelKeys(channel).any{kotlin.math.abs(it.sourceTime-source)<=.001})a.removeChannel(source,channel).keys
        else a.withChannel(source,channel,channel.get(a.poseAt(source))).keys)
}
internal fun VideoLayer.placementMarkerTimes():List<Double> =
    (placementKeys+clip.appearance.keys).filter{it.sourceTime in clip.start..clip.end}.map{start+clip.timeMap.localAt(it.sourceTime)}.distinct().sorted()

/** 일반 배치 조절은 기존 키가 있는 채널에서 현재 위치만 수정한다. */
internal fun VideoLayer.setPlacementValue(time:Double,channel:ClipMotionChannel,value:Float):VideoLayer{
    if(channel !in pipPlacementChannels||!value.isFinite())return this
    val target=if(channel==ClipMotionChannel.OPACITY)this else copy(layout=null)
    if(target.layout==null&&target.placementKeys.any{channel in it.channels})
        return target.editPlacementKey(time.coerceIn(target.start,target.end),channel,value,true)
    return when(channel){
        ClipMotionChannel.X->target.copy(x=value.coerceIn(-1f,2f))
        ClipMotionChannel.Y->target.copy(y=value.coerceIn(-1f,2f))
        ClipMotionChannel.SCALE->target.copy(scale=value.coerceIn(.1f,3f))
        ClipMotionChannel.OPACITY->target.copy(opacity=value.coerceIn(0f,1f))
        else->target
    }
}
