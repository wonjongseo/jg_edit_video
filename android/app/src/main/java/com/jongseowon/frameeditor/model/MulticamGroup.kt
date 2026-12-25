package com.jongseowon.frameeditor.model

import java.util.UUID
import kotlin.math.*

data class MulticamAngle(val clip:EditClip,val offset:Double=0.0)
data class MulticamCut(val id:String=UUID.randomUUID().toString().uppercase(),val time:Double,val angleId:String)
data class MulticamGroup(val id:String=UUID.randomUUID().toString().uppercase(),val angles:List<MulticamAngle>,val cuts:List<MulticamCut>,val masterAngleId:String?=null) {
    val start get()=angles.maxOfOrNull{it.offset}?:0.0
    val end get()=angles.minOfOrNull{it.offset+it.clip.duration}?:0.0
    val duration get()=(end-start).coerceAtLeast(0.0)
    val valid get()=id.isNotBlank() && angles.size in 2..4 && angles.map{it.clip.id}.distinct().size==angles.size &&
        angles.all{it.offset.isFinite()&&!it.clip.isImage&&it.clip.duration>0} && duration>=.1 &&
        cuts.size in 1..256 && cuts.map{it.id}.distinct().size==cuts.size && cuts.all{it.id.isNotBlank()&&it.time.isFinite()&&it.time in 0.0..(duration-.05)&&angles.any{a->a.clip.id==it.angleId}} &&
        abs(cuts.first().time)<.00001 && cuts.zipWithNext().all{(a,b)->b.time-a.time>=.05}
    fun masterCue(project:EditProject):AudioLayer? {
        val angle=angles.firstOrNull{it.clip.id==masterAngleId}?:return null
        val c=angle.clip
        if(!valid||c.speedCurve!=null||c.speed !in .25..4.0||c.originalAudioDetached)return null
        val i=project.clips.indexOfFirst{it.id==cuts.first().id}
        if(i<0||project.clips.drop(i).take(cuts.size)!=render())return null
        val startAt=MainClipIndex(project.clips).start(cuts.first().id)?:return null
        return AudioLayer(id="multicam-master:"+id,fileName=c.fileName,name="Multicam master",sourceDuration=c.sourceDuration,
            sourceStart=c.timeMap.sourceAt(start-angle.offset),sourceEnd=c.timeMap.sourceAt(end-angle.offset),start=startAt,speed=c.speed,
            volume=c.appearance.volume,fadeIn=c.appearance.fadeIn,fadeOut=c.appearance.fadeOut,gainKeys=c.appearance.originalGainKeys,noiseThreshold=c.appearance.noiseThreshold,pitchSemitones=c.appearance.pitchSemitones)
    }
    fun render():List<EditClip>{
        require(valid)
        return cuts.mapIndexed{i,cut->
            val angle=angles.first{it.clip.id==cut.angleId}
            val source=angle.clip
            val from=source.timeMap.sourceAt(start+cut.time-angle.offset)
            val to=source.timeMap.sourceAt(start+(cuts.getOrNull(i+1)?.time?:duration)-angle.offset)
            require(to>from)
            source.copy(id=cut.id,start=from,end=to,appearance=source.appearance.copy(
                transition="none",animationIn="none",animationOut="none",fadeIn=0.0,fadeOut=0.0))
        }
    }
    fun switch(time:Double,angleId:String):MulticamGroup {
        if(!time.isFinite()||time !in 0.0..(duration-.05)||angles.none{it.clip.id==angleId})return this
        val near=cuts.firstOrNull{abs(it.time-time)<.05}
        val next=if(near!=null)cuts.map{if(it.id==near.id)it.copy(angleId=angleId)else it}
            else if(cuts.size<256) (cuts+MulticamCut(time=time,angleId=angleId)).sortedBy{it.time} else cuts
        return copy(cuts=next).takeIf{it.valid}?:this
    }
    fun replace(project:EditProject,originalIds:List<String>,previous:MulticamGroup?=null):EditProject? {
        if(!valid||originalIds.isEmpty())return null
        val i=project.clips.indexOfFirst{it.id==originalIds.first()}
        if(i<0||project.clips.drop(i).take(originalIds.size).map{it.id}!=originalIds)return null
        // Refuse to overwrite individually edited cuts. Original source media remains referenced in the group.
        if(previous!=null && project.clips.drop(i).take(originalIds.size)!=previous.render())return null
        val next=project.clips.take(i)+render()+project.clips.drop(i+originalIds.size)
        return project.copy(clips=next,multicamGroups=project.multicamGroups.filterNot{it.id==id}+this)
    }
}

/** Estimate a common recording start from log-amplitude envelopes; ambiguous alignments are rejected. */
object MulticamAudioAlignment {
    fun estimate(reference:List<Double>,candidate:List<Double>,step:Double=.05,maxOffset:Double=10.0):Double? {
        if(reference.size<40||candidate.size<40)return null
        val a=reference.map{ln(1+100*it.coerceAtLeast(0.0))};val b=candidate.map{ln(1+100*it.coerceAtLeast(0.0))}
        val maxLag=(maxOffset/step).toInt()
        val scores=mutableListOf<Pair<Int,Double>>()
        for(lag in -maxLag..maxLag){
            val lo=maxOf(0,lag);val hi=minOf(a.size,b.size+lag)
            if(hi-lo<maxOf(40,minOf(a.size,b.size)/4))continue
            val n=hi-lo;var sx=0.0;var sy=0.0;var xx=0.0;var yy=0.0;var xy=0.0
            for(i in lo until hi){val x=a[i];val y=b[i-lag];sx+=x;sy+=y;xx+=x*x;yy+=y*y;xy+=x*y}
            val vx=xx-sx*sx/n;val vy=yy-sy*sy/n
            if(vx/n<.005||vy/n<.005)continue
            val score=(xy-sx*sy/n)/sqrt(vx*vy)
            if(score.isFinite())scores.add(lag to score)
        }
        val best=scores.maxByOrNull{it.second}?:return null
        val rival=scores.filter{abs(it.first-best.first)>3}.maxOfOrNull{it.second}?:-1.0
        return if(best.second>=.65&&best.second-rival>=.06)best.first*step else null
    }
}

/** Build a transient video-wall composition. One composition clock keeps all
 * camera angles synchronized without independent player drift. The review
 * audio is the chosen master (or first camera); final cuts use their own mix. */
internal fun MulticamGroup.monitorProject(project:EditProject):EditProject? {
    if(!valid||angles.any{it.clip.speedCurve!=null})return null
    val parts=angles.mapIndexed{i,a->
        val c=a.clip
        c.copy(id="monitor:"+i+":"+c.id,start=c.timeMap.sourceAt(start-a.offset),
            end=c.timeMap.sourceAt(end-a.offset),appearance=ClipAppearance())
    }
    if(parts.any{kotlin.math.abs(it.duration-duration)>.002})return null
    val masterIndex=angles.indexOfFirst{it.clip.id==masterAngleId}.coerceAtLeast(0)
    val main=parts[masterIndex].copy(id="monitor-main",originalAudioDetached=angles[masterIndex].clip.originalAudioDetached)
    val layers=parts.mapIndexed{i,c->
        val rows=if(parts.size<=2)1 else 2
        val col=i%2
        val row=i/2
        val x=if(parts.size==3&&i==2).5 else (col+.5)/2
        val y=(row+.5)/rows
        VideoLayer(id="monitor-layer:"+i,clip=c,start=0.0,layout=LayoutCell(x,y,.5,1.0/rows,false))
    }
    return project.copy(clips=listOf(main),audio=emptyList(),overlays=emptyList(),videoLayers=layers,
        canvasRatio="16:9",tracks=TimelineTracks(states=mapOf("main" to TrackState(hidden=true))),
        multicamGroups=emptyList(),compoundGroups=emptyList(),exportOptions=ExportOptions())
}
