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
    val left=if(clip.timeMap.localAt(source)>=.05)clip.copy(end=source,splitFragment=true,appearance=a.copy(animationOut="none",transition="none",fadeOut=0.0))else null
    val right=if(clip.duration-clip.timeMap.localAt(source)>=.05)clip.copy(id=if(left==null)clip.id else UUID.randomUUID().toString().uppercase(),start=source,splitFragment=true,appearance=a.copy(animationIn="none",fadeIn=0.0))else null
    return copy(clips=clips.take(index)+listOfNotNull(left,still,right)+clips.drop(index+1))
}
