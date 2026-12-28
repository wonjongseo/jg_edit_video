package com.jongseowon.frameeditor.model

import java.util.UUID

/** Source image insert; original media and independent overlay timing are not overwritten. */
fun EditProject.insertFreeze(clipId:String,source:Double,fileName:String,seconds:Double):EditProject? {
    if(!source.isFinite()||!seconds.isFinite()||seconds !in .5..60.0)return null
    val index=clips.indexOfFirst{it.id==clipId}
    if(index<0)return null
    val clip=clips[index]
    if(clip.isImage||source !in clip.start..clip.end)return null
    val a=clip.appearance
    val stillAppearance=a.copy(pose=a.poseAt(source),keys=emptyList(),panZoomStart=null,panZoomEnd=null,
        animationIn="none",animationOut="none",animationLoop="none",transition="none",volume=0f,fadeIn=0.0,fadeOut=0.0,
        mosaicRegions=a.mosaicRegions.filter{it.activeAt(source)}.map{r->r.copy(start=0.0,end=seconds,box=r.evaluator().boxAt(source),keys=emptyList())},
        videoEffects=a.videoEffects.filter{it.activeAt(source)}.map{it.copy(sourceStart=0.0,sourceEnd=seconds)})
    val still=EditClip(fileName=fileName,end=seconds,sourceDuration=seconds,isImage=true,derivedEditLabel="정지 프레임",appearance=stillAppearance)
    return insertStill(clipId,source,still)
}

/** Insert the captured still without applying the source clip's effects a second time. */
internal fun EditProject.insertStillAtCursor(time:Double,still:EditClip):EditProject? {
    if(!time.isFinite())return null
    val location=MainClipIndex(clips).locate(time)?:return null
    return insertStill(location.clip.id,location.source,still)
}

private fun EditProject.insertStill(clipId:String,source:Double,still:EditClip):EditProject? {
    val index=clips.indexOfFirst{it.id==clipId}
    if(index<0||!still.isImage||still.duration<=0)return null
    val clip=clips[index]
    val a=clip.appearance
    val local=clip.timeMap.localAt(source)
    val cut=when{local<.05->clip.start;clip.duration-local<.05->clip.end;else->source}
    val left=if(clip.timeMap.localAt(cut)>=.05)clip.copy(end=cut,splitFragment=true,appearance=a.copy(animationOut="none",transition="none",transitionTarget=null,transitionBefore=null,transitionAfter=null,fadeOut=0.0))else null
    val right=if(clip.duration-clip.timeMap.localAt(cut)>=.05)clip.copy(id=if(left==null)clip.id else UUID.randomUUID().toString().uppercase(),start=cut,splitFragment=true,appearance=a.copy(animationIn="none",fadeIn=0.0))else null
    val before=clips.take(index).toMutableList()
    val inserted=if(right==null)still.copy(appearance=still.appearance.copy(transition=a.transition,transitionTarget=a.transitionTarget,transitionBefore=a.transitionBefore,transitionAfter=a.transitionAfter))else still
    if(left==null&&before.isNotEmpty()&&before.last().appearance.transitionTarget==clip.id){
        val previous=before.last();before[before.lastIndex]=previous.copy(appearance=previous.appearance.copy(transitionTarget=inserted.id))
    }
    val boundary=before.sumOf(EditClip::duration)+clip.timeMap.localAt(cut)
    val durationAfter=duration+still.duration
    return copy(clips=before+listOfNotNull(left,inserted,right)+clips.drop(index+1),
        overlays=overlays.map{if(it.drawing==null&&!trackState(it.id).locked&&it.start>=boundary-1e-7)it.moveBy(still.duration,durationAfter)else it},
        audio=audio.map{if(it.originalClipId==null&&!trackState(it.id).locked&&it.start>=boundary-1e-7)it.moveBy(still.duration,durationAfter)else it},
        videoLayers=videoLayers.map{if(!trackState(it.id).locked&&it.start>=boundary-1e-7)it.copy(start=it.start+still.duration)else it})
}
