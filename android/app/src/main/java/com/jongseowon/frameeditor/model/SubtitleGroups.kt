package com.jongseowon.frameeditor.model

import java.util.UUID

internal data class SubtitleGroup(val id:String,val members:List<TextOverlay>)
internal enum class SubtitleGroupAction{SHOW,HIDE,LOCK,UNLOCK,UNGROUP,DELETE}

internal fun EditProject.subtitleGroups():List<SubtitleGroup> = overlays.filter{!it.sticker&&it.drawing==null&&it.subtitleGroup!=null}
    .groupBy{requireNotNull(it.subtitleGroup)}.map{(id,items)->SubtitleGroup(id,items.sortedWith(compareBy<TextOverlay>{it.start}.thenBy{it.id}))}
    .sortedBy{it.members.first().start}

internal fun EditProject.translationCandidates():List<TextOverlay>{
    val states=editorLanes().flatMap{l->l.entries.map{it.id to (tracks.states[l.id]?:TrackState())}}.toMap()
    val limit=duration
    return overlays.filter{item->!item.sticker&&item.drawing==null&&item.text.isNotBlank()&&item.start.isFinite()&&item.end.isFinite()&&item.end>item.start&&item.start<limit&&item.end>0&&
        !item.subtitleLocked&&!item.subtitleHidden&&states[item.id]?.locked!=true&&states[item.id]?.hidden!=true}
}
internal fun EditProject.translationEligible(item:TextOverlay):Boolean =
    !item.sticker&&item.drawing==null&&item.text.isNotBlank()&&item.start.isFinite()&&item.end.isFinite()&&
    item.end>item.start&&item.start<duration&&item.end>0&&!trackState(item.id).locked&&!trackState(item.id).hidden

internal fun EditProject.retranslationSources(group:SubtitleGroup):List<TextOverlay>?{
    if(subtitleGroups().firstOrNull{it.id==group.id}!=group||overlays.map{it.id}.distinct().size!=overlays.size)return null
    val originals=overlays.associateBy{it.id};val memberIds=group.members.map{it.id}.toSet()
    val sources=group.members.map{member->
        if(!translationEligible(member))return null
        val source=originals[member.subtitleSourceId]?:return null
        if(source.id in memberIds||!translationEligible(source)||source.start!=member.start||source.end!=member.end)return null
        source
    }
    return sources.takeIf{it.isNotEmpty()&&it.map{v->v.id}.distinct().size==it.size}
}
internal fun EditProject.applySubtitleGroup(group:SubtitleGroup,action:SubtitleGroupAction):EditProject?{
    if(subtitleGroups().firstOrNull{it.id==group.id}!=group)return null
    if(action !in listOf(SubtitleGroupAction.LOCK,SubtitleGroupAction.UNLOCK)&&group.members.any{trackState(it.id).locked})return null
    val ids=group.members.map{it.id}.toSet()
    // Freeze existing row assignments so deleting a group does not repack unrelated/locked tracks.
    val frozen=freezeTracks()
    val next=copy(tracks=frozen,overlays=overlays.mapNotNull{item->
        if(item.id !in ids)item else when(action){
            SubtitleGroupAction.SHOW->item.copy(subtitleHidden=false)
            SubtitleGroupAction.HIDE->item.copy(subtitleHidden=true)
            SubtitleGroupAction.LOCK->item.copy(subtitleLocked=true)
            SubtitleGroupAction.UNLOCK->item.copy(subtitleLocked=false)
            SubtitleGroupAction.UNGROUP->item.copy(subtitleGroup=null)
            SubtitleGroupAction.DELETE->null
        }
    })
    return next.takeIf{permitsTrackEdit(it)}
}

/** 1:1 원문과 동일한 스냅샷에서만 적용. 신규 그룹은 별도 행을 쓰고, 재번역은 기존 ID/서식/위치를 보존. */
internal fun EditProject.applyTranslation(originals:List<TextOverlay>,translated:List<String>,language:String,
    keepOriginal:Boolean,group:SubtitleGroup?=null):EditProject?{
    if(language.isBlank()||originals.isEmpty()||originals.size!=translated.size||translated.any{it.isBlank()}||
        originals.map{it.id}.distinct().size!=originals.size||overlays.map{it.id}.distinct().size!=overlays.size)return null
    val lookup=overlays.associateBy{it.id}
    val eligible=translationCandidates().map{it.id}.toSet()
    if(originals.any{lookup[it.id]!=it||it.id !in eligible})return null
    val values=originals.map{it.id}.zip(translated).toMap()
    if(group!=null){
        val sources=retranslationSources(group)?:return null
        if(sources.map{it.id}.toSet()!=values.keys)return null
        val ids=group.members.map{it.id}.toSet()
        return copy(overlays=overlays.map{item->if(item.id in ids)item.copy(text=values.getValue(requireNotNull(item.subtitleSourceId)),subtitleLanguage=language)else item})
            .takeIf{permitsTrackEdit(it)}
    }
    if(!keepOriginal)return copy(overlays=overlays.map{item->values[item.id]?.let{item.copy(text=it,subtitleLanguage=language,fitExplicitLines=true)}?:item})
        .takeIf{permitsTrackEdit(it)}
    val groupId=UUID.randomUUID().toString()
    val tracks=freezeTracks()
    val rows=mutableMapOf<String,String>()
    val assignments=tracks.assignments.toMutableMap()
    val results=originals.zip(translated).map{(item,value)->
        val row=tracks.assignments[item.id]?:item.id
        val newRow=rows.getOrPut(row){"text:"+UUID.randomUUID()}
        val id=UUID.randomUUID().toString().uppercase()
        assignments[id]=newRow
        item.copy(id=id,text=value,fitExplicitLines=true,y=(item.y+.09f).coerceAtMost(.95f),
            keyframes=item.keyframes.map{it.copy(pose=it.pose.copy(y=(it.pose.y+.09f).coerceAtMost(.95f)))},
            subtitleGroup=groupId,subtitleSourceId=item.id,subtitleLanguage=language,subtitleHidden=false,subtitleLocked=false)
    }
    return copy(overlays=overlays+results,tracks=tracks.copy(assignments=assignments,order=tracks.order+rows.values))
        .takeIf{permitsTrackEdit(it)}
}
