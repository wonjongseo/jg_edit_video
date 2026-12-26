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
    if(speedFactor!=null&&clips.any{it.id in group.members&&(it.speedCurve!=null||it.speed*speedFactor !in .25..10.0)})return null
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
            !c.speed.isFinite()||c.speed !in .25..10.0||!c.duration.isFinite()||c.duration<=0
    })return null
    val first=clips.indexOfFirst{it.id==group.members.first()}
    val next=copy(clips=clips.take(first)+members+clips.drop(first+members.size),
        compoundGroups=compoundGroups.map{if(it.id==group.id)it.copy(members=members.map{c->c.id})else it})
    return next.takeIf{permitsTrackEdit(it)}
}
