package com.jongseowon.frameeditor.model

/** Stable, project-persisted lane IDs; legacy projects are packed deterministically. */
data class TrackState(val name:String="",val locked:Boolean=false,val hidden:Boolean=false)
data class TimelineTracks(val assignments:Map<String,String> = emptyMap(),val states:Map<String,TrackState> = emptyMap(),val order:List<String> = emptyList())
internal data class LaneEntry(val id:String,val kind:String,val start:Double,val end:Double)
internal data class EditorLane(val id:String,val kind:String,val entries:List<LaneEntry>)
internal fun EditProject.laneEntries():List<LaneEntry> = overlays.map{LaneEntry(it.id,if(it.drawing!=null)"drawing" else if(it.sticker)"sticker" else "text",it.start,it.end)}+
    audio.map{LaneEntry(it.id,"audio",it.start,it.end)}+videoLayers.map{LaneEntry(it.id,"pip",it.start,it.end)}
private fun overlap(a:LaneEntry,b:LaneEntry)=a.start<b.end-.000001&&b.start<a.end-.000001
internal fun EditProject.editorLanes():List<EditorLane>{
    val rows=linkedMapOf<String,MutableList<LaneEntry>>()
    val entries=laneEntries().filter{it.end>it.start}
    // Explicit assignments are honored before automatic packing, so a newly inserted
    // item cannot displace an existing named/locked lane.
    fun place(e:LaneEntry,preferred:String?){
        val valid=preferred?.takeIf{it.startsWith(e.kind+":") && rows[it].orEmpty().none{b->overlap(e,b)}}
        val id=valid?:generateSequence(0){it+1}.map{e.kind+":"+it}.first{key->
            tracks.states[key]?.locked!=true && tracks.states[key]?.hidden!=true && rows[key].orEmpty().none{overlap(e,it)}}
        rows.getOrPut(id){mutableListOf()}.add(e)
    }
    entries.filter{tracks.assignments[it.id]!=null}.sortedWith(compareByDescending<LaneEntry>{tracks.states[tracks.assignments[it.id]]?.locked==true}.thenBy{it.start}).forEach{place(it,tracks.assignments[it.id])}
    entries.filter{tracks.assignments[it.id]==null}.sortedBy{it.start}.forEach{place(it,null)}
    val order=tracks.order.filter{it in rows}.distinct()+rows.keys.filterNot{it in tracks.order}
    return order.map{id->EditorLane(id,id.substringBefore(":"),rows.getValue(id).sortedBy{it.start})}
}
internal fun EditProject.trackId(itemId:String):String? = when {
    itemId=="main" || clips.any{it.id==itemId}->"main"
    itemId.startsWith("original:")->"original"
    else->editorLanes().firstOrNull{lane->lane.entries.any{it.id==itemId}}?.id
}
internal fun EditProject.trackState(itemId:String):TrackState {
    val row=tracks.states[trackId(itemId)]?:TrackState()
    val item=overlays.firstOrNull{it.id==itemId}?:return row
    return row.copy(locked=row.locked||item.subtitleLocked,hidden=row.hidden||item.subtitleHidden)
}
internal fun EditProject.freezeTracks():TimelineTracks {
    val lanes=editorLanes()
    return tracks.copy(assignments=lanes.flatMap{l->l.entries.map{it.id to l.id}}.toMap(),order=lanes.map{it.id})
}
internal fun EditProject.updateTrack(id:String,state:TrackState):EditProject {
    val t=freezeTracks()
    return copy(tracks=t.copy(states=t.states+(id to state.copy(name=state.name.trim().take(80)))))
}
internal fun EditProject.reorderTrack(id:String,delta:Int):EditProject {
    val t=freezeTracks();val list=t.order.toMutableList();val i=list.indexOf(id)
    if(i<0||t.states[id]?.locked==true)return this
    val j=(i+delta).coerceIn(0,list.lastIndex)
    if(t.states[list[j]]?.locked==true)return this
    list.add(j,list.removeAt(i))
    return copy(tracks=t.copy(order=list))
}
/** Move an item to the requested lane; the moved item owns the target overlap.
 * Displaced unlocked items are repacked without altering their time or identity. */
internal fun EditProject.moveToLane(itemId:String,target:String):EditProject {
    val lanes=editorLanes();val source=lanes.firstOrNull{l->l.entries.any{it.id==itemId}}?:return this
    val e=source.entries.first{it.id==itemId};val dest=lanes.firstOrNull{it.id==target}
    if(!target.startsWith(e.kind+":")||trackState(itemId).locked||tracks.states[source.id]?.locked==true||tracks.states[target]?.locked==true||tracks.states[target]?.hidden==true)return this
    val t=freezeTracks();val displaced=dest?.entries.orEmpty().filter{it.id!=itemId&&overlap(e,it)}
    if(displaced.any{trackState(it.id).locked})return this
    val assignment=t.assignments.toMutableMap()
    assignment[itemId]=target
    // Allocate collisions outside the destination and honor existing locked lanes.
    val occupied=laneEntries().filter{it.id!=itemId&&displaced.none{d->d.id==it.id}}.toMutableList()
    occupied.add(e)
    for(d in displaced){
        val lane=generateSequence(0){it+1}.map{e.kind+":"+it}.first{k->k!=target&&t.states[k]?.locked!=true&&t.states[k]?.hidden!=true&&occupied.none{assignment[it.id]==k&&overlap(d,it)}}
        assignment[d.id]=lane;occupied.add(d)
    }
    return copy(tracks=t.copy(assignments=assignment,order=(t.order+target+assignment.values).distinct()))
}
/** A drag changes time and lane in one transaction. The moved item owns the collision
 * even when its new range overlaps a previously assigned item. */
internal fun EditProject.dragLaneItem(itemId:String,target:String,delta:Double):EditProject {
    if(!delta.isFinite())return this
    val lanes=editorLanes()
    val source=lanes.firstOrNull{l->l.entries.any{it.id==itemId}}?:return this
    val dest=lanes.firstOrNull{it.id==target}?:return this
    if(source.kind!=dest.kind||trackState(itemId).locked||tracks.states[source.id]?.locked==true||
        tracks.states[target]?.locked==true||tracks.states[target]?.hidden==true)return this
    val entry=source.entries.first{it.id==itemId}
    val shift=delta.coerceIn(-entry.start,(duration-entry.end).coerceAtLeast(-entry.start))
    val t=freezeTracks()
    val next=copy(tracks=t,
        overlays=overlays.map{if(it.id==itemId)it.moveBy(shift,duration)else it},
        audio=audio.map{if(it.id==itemId)it.moveBy(shift,duration)else it},
        videoLayers=videoLayers.map{if(it.id==itemId)it.copy(start=(it.start+shift).coerceAtLeast(0.0))else it})
    val moved=next.laneEntries().firstOrNull{it.id==itemId}?:return this
    val conflicts=next.laneEntries().filter{it.id!=itemId&&t.assignments[it.id]==target&&overlap(it,moved)}
    if(conflicts.any{trackState(it.id).locked})return this
    val assigned=t.assignments.toMutableMap()
    assigned[itemId]=target
    val occupied=next.laneEntries().filter{it.id!=itemId&&conflicts.none{c->c.id==it.id}}.toMutableList()
    occupied.add(moved)
    for(c in conflicts){
        val destId=generateSequence(0){it+1}.map{c.kind+":"+it}.first{k->k!=target&&
            t.states[k]?.locked!=true&&t.states[k]?.hidden!=true&&occupied.none{assigned[it.id]==k&&overlap(it,c)}}
        assigned[c.id]=destId;occupied.add(c)
    }
    return next.copy(tracks=t.copy(assignments=assigned,order=(t.order+target+assigned.values).distinct()))
}
internal fun EditProject.visibleOverlays():List<TextOverlay> {
    val lanes=editorLanes();val rank=lanes.mapIndexed{i,l->l.id to i}.toMap();val map=lanes.flatMap{l->l.entries.map{it.id to l.id}}.toMap()
    val visible=overlays.filter{!it.subtitleHidden&&tracks.states[map[it.id]]?.hidden!=true}
    return if(tracks.order.isEmpty())visible else visible.sortedByDescending{rank[map[it.id]]?:Int.MAX_VALUE}
}
internal fun EditProject.visibleAudio():List<AudioLayer> {
    val lanes=editorLanes().flatMap{l->l.entries.map{it.id to l.id}}.toMap()
    return audio.filter{tracks.states[lanes[it.id]]?.hidden!=true}
}
internal fun EditProject.visibleVideoLayers():List<VideoLayer> {
    val lanes=editorLanes();val rank=lanes.mapIndexed{i,l->l.id to i}.toMap();val map=lanes.flatMap{l->l.entries.map{it.id to l.id}}.toMap()
    val visible=videoLayers.filter{tracks.states[map[it.id]]?.hidden!=true}
    return if(tracks.order.isEmpty())visible.sortedByDescending{it.start} else visible.sortedBy{rank[map[it.id]]?:Int.MAX_VALUE}
}
internal fun EditProject.permitsTrackEdit(next:EditProject):Boolean {
    if(tracks.states["main"]?.locked==true&&clips!=next.clips)return false
    val nextOverlays=next.overlays.associateBy{it.id}
    for(item in overlays.filter{it.subtitleLocked}){
        val changed=nextOverlays[item.id]?:return false
        if(changed.copy(subtitleLocked=true)!=item||trackId(item.id)!=next.trackId(item.id))return false
    }
    val locked=editorLanes().filter{tracks.states[it.id]?.locked==true}.flatMap{it.entries}.map{it.id}.toSet()
    if(locked.any{trackId(it)!=next.trackId(it)})return false
    if(overlays.filter{it.id in locked}!=next.overlays.filter{it.id in locked})return false
    if(audio.filter{it.id in locked}!=next.audio.filter{it.id in locked})return false
    if(videoLayers.filter{it.id in locked}!=next.videoLayers.filter{it.id in locked})return false
    if(tracks.states["original"]?.locked==true&&clips.map{Triple(it.id,it.originalAudioDetached,Triple(it.appearance.volume,it.appearance.fadeIn to it.appearance.fadeOut,it.appearance.originalGainKeys to (it.appearance.noiseThreshold to it.appearance.pitchSemitones)))}!=
        next.clips.map{Triple(it.id,it.originalAudioDetached,Triple(it.appearance.volume,it.appearance.fadeIn to it.appearance.fadeOut,it.appearance.originalGainKeys to (it.appearance.noiseThreshold to it.appearance.pitchSemitones)))})return false
    return true
}
