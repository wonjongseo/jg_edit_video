package com.jongseowon.frameeditor.model

import java.util.UUID

/** Non-destructive groups retain editable member clip IDs and source files. */
data class CompoundGroup(val id:String=UUID.randomUUID().toString(),val name:String,val members:List<String>)
internal fun EditProject.validCompounds():List<CompoundGroup>{
    val ids=clips.map{it.id};val occupied=mutableSetOf<String>()
    return compoundGroups.filter{g->
        val i=ids.indexOf(g.members.firstOrNull())
        val valid=g.members.size>=2&&i>=0&&ids.drop(i).take(g.members.size)==g.members&&g.members.none{it in occupied}
        if(valid)occupied.addAll(g.members)
        valid
    }
}
internal fun EditProject.createCompound(ids:List<String>,name:String):EditProject?{
    if(ids.size<2||ids.distinct().size!=ids.size||ids.any{id->validCompounds().any{id in it.members}}||ids.any{id->multicamGroups.any{g->g.cuts.any{it.id==id}}})return null
    val i=clips.indexOfFirst{it.id==ids.first()}
    if(i<0||clips.drop(i).take(ids.size).map{it.id}!=ids)return null
    return copy(compoundGroups=validCompounds()+CompoundGroup(name=name.trim().take(80),members=ids))
}
internal fun EditProject.moveMainUnit(id:String,targetIndex:Int):EditProject{
    val from=clips.indexOfFirst{it.id==id};if(from<0)return this
    val group=validCompounds().firstOrNull{id in it.members}
    val ids=group?.members?:listOf(id)
    val members=clips.filter{it.id in ids}
    val rest=clips.filterNot{it.id in ids}.toMutableList()
    val target=clips.getOrNull(targetIndex.coerceIn(0,clips.lastIndex))?:return this
    if(target.id in ids)return this
    val other=validCompounds().firstOrNull{target.id in it.members}
    val anchor=if(targetIndex>from)other?.members?.lastOrNull()?:target.id else other?.members?.firstOrNull()?:target.id
    val insertion=rest.indexOfFirst{it.id==anchor}.let{if(it<0)rest.size else if(targetIndex>from)it+1 else it}
    rest.addAll(insertion,members)
    return copy(clips=rest)
}
internal fun EditProject.adjustCompound(group:CompoundGroup,speedFactor:Double?=null,volume:Float?=null):EditProject?{
    if(group !in validCompounds()||speedFactor?.let{!it.isFinite()||it !in .25..4.0}==true)return null
    if(speedFactor!=null&&clips.any{it.id in group.members&&(it.speedCurve!=null||it.speed*speedFactor !in .1..10.0)})return null
    return copy(clips=clips.map{c->if(c.id !in group.members)c else c.copy(
        speed=if(speedFactor==null)c.speed else c.speed*speedFactor,
        appearance=if(volume==null)c.appearance else c.appearance.copy(volume=volume.coerceIn(0f,2f)))})
}

/** Commit the isolated member draft as one history entry. Never replace a stale
 * group, import foreign media, or reorder unrelated clips. */
internal fun EditProject.replaceCompoundMembers(group:CompoundGroup,members:List<EditClip>):EditProject?{
    if(group !in validCompounds()||members.size!=group.members.size||
        members.map{it.id}.toSet()!=group.members.toSet()||members.map{it.id}.distinct().size!=members.size)return null
    val original=clips.filter{it.id in group.members}.associateBy{it.id}
    if(members.any{c->
        val old=original[c.id]?:return null
        c.fileName!=old.fileName||c.sourceDuration!=old.sourceDuration||c.isImage!=old.isImage||
            !c.start.isFinite()||!c.end.isFinite()||c.start<0||c.end>c.sourceDuration+.000001||c.end-c.start<.05||
            !c.speed.isFinite()||c.speed !in .1..10.0||!c.duration.isFinite()||c.duration<=0
    })return null
    val first=clips.indexOfFirst{it.id==group.members.first()}
    val next=copy(clips=clips.take(first)+members+clips.drop(first+members.size),
        compoundGroups=compoundGroups.map{if(it.id==group.id)it.copy(members=members.map{c->c.id})else it})
    return next.takeIf{permitsTrackEdit(it)}
}

/** Compound handles use member boundaries in displayed time, not the first member's source limits. */
internal fun EditProject.compoundTrimAnchors(group:CompoundGroup,leading:Boolean):List<Double>{
    val members=clips.filter{it.id in group.members}
    val total=members.sumOf(EditClip::duration)
    var cursor=0.0
    val boundaries=buildList{add(0.0);members.forEach{cursor+=it.duration;add(cursor)}}
    return if(leading)boundaries.filter{it<=total-.1}.map{it}
        else boundaries.filter{it>=.1}.map{it-total}
}

internal data class CompoundTrimPlan(val project:EditProject,val edgeClip:EditClip,val duration:Double)

/** Non-destructive whole-unit trim, one undo entry, preserving member IDs and source maps. */
internal fun EditProject.trimCompoundEdge(group:CompoundGroup,leading:Boolean,delta:Double):CompoundTrimPlan?{
    if(!delta.isFinite()||group !in validCompounds()||tracks.states["main"]?.locked==true)return null
    val index=clips.indexOfFirst{it.id==group.members.first()}
    val members=clips.subList(index,index+group.members.size)
    val total=members.sumOf(EditClip::duration)
    if(total<.1)return null
    val low=if(leading)delta.coerceIn(0.0,total-.1)else 0.0
    val high=if(leading)total else (total+delta).coerceIn(.1,total)
    var cursor=0.0
    val retained=members.mapNotNull{clip->
        val start=cursor;cursor+=clip.duration
        val lo=maxOf(start,low);val hi=minOf(cursor,high)
        if(hi-lo<.000001)null
        else if(lo<=start+1e-7&&hi>=cursor-1e-7)clip
        else clip.copy(start=clip.timeMap.sourceAt(lo-start),end=clip.timeMap.sourceAt(hi-start),splitFragment=true,
            appearance=clip.appearance.copy(
                animationIn=if(lo>start+1e-7)"none" else clip.appearance.animationIn,
                fadeIn=if(lo>start+1e-7)0.0 else clip.appearance.fadeIn,
                animationOut=if(hi<cursor-1e-7)"none" else clip.appearance.animationOut,
                fadeOut=if(hi<cursor-1e-7)0.0 else clip.appearance.fadeOut))
    }.toMutableList()
    if(retained.isEmpty())return null
    val newDuration=retained.sumOf(EditClip::duration)
    if(newDuration<.099999)return null
    val before=clips.take(index).toMutableList()
    if(before.isNotEmpty()&&retained.first().id!=members.first().id){
        val prior=before.last()
        before[before.lastIndex]=prior.copy(appearance=prior.appearance.copy(transition="none",transitionTarget=null,transitionBefore=null,transitionAfter=null))
    }
    if(retained.last().id!=members.last().id){
        val last=retained.last()
        retained[retained.lastIndex]=last.copy(appearance=last.appearance.copy(transition="none",transitionTarget=null,transitionBefore=null,transitionAfter=null))
    }
    val next=copy(clips=before+retained+clips.drop(index+members.size),
        compoundGroups=compoundGroups.flatMap{if(it.id!=group.id)listOf(it)else if(retained.size>=2)listOf(it.copy(members=retained.map(EditClip::id)))else emptyList()})
    if(!permitsTrackEdit(next))return null
    return CompoundTrimPlan(next,if(leading)retained.first()else retained.last(),newDuration)
}
