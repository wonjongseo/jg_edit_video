package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class AdvancedParity05Test {
    private fun clip(id:String)=EditClip(id=id,fileName="$id.mp4",end=4.0,sourceDuration=4.0)
    private fun project()=EditProject(createdAt="2026-12-25",clips=listOf(clip("a"),clip("b"),clip("c"),clip("d")))
    @Test fun collisionMovesOldItemWithoutRetimingAndLockBlocksChanges(){
        val a=TextOverlay(id="a1",text="A",start=0.0,end=3.0)
        val b=TextOverlay(id="b1",text="B",start=1.0,end=4.0)
        val p=project().copy(overlays=listOf(a,b))
        val target=p.trackId(a.id)!!
        val moved=p.moveToLane(b.id,target)
        assertEquals(target,moved.trackId(b.id))
        assertNotEquals(target,moved.trackId(a.id))
        assertEquals(p.overlays,moved.overlays)
        val locked=moved.updateTrack(target,TrackState("Subtitles",locked=true))
        assertFalse(locked.permitsTrackEdit(locked.copy(overlays=listOf(a,b.copy(text="edited")))))
        assertTrue(locked.permitsTrackEdit(locked.updateTrack(target,TrackState("Subtitles",locked=false))))
        assertEquals(locked,locked.moveToLane(b.id,locked.trackId(a.id)!!))
    }
    @Test fun hiddenTrackIsExcludedFromRenderAndUndoRestoresState(){
        val overlay=TextOverlay(id="text",text="caption",start=0.0,end=2.0)
        val sound=AudioLayer(id="audio",fileName="audio.m4a",name="Music",sourceDuration=3.0)
        val p=project().copy(overlays=listOf(overlay),audio=listOf(sound))
        val hidden=p.updateTrack(p.trackId(overlay.id)!!,TrackState("Captions",hidden=true))
            .updateTrack(p.trackId(sound.id)!!,TrackState("Music",hidden=true))
        assertTrue(hidden.visibleOverlays().isEmpty())
        assertTrue(hidden.visibleAudio().isEmpty())
        assertEquals(p,ProjectSnapshot.of(p).applyTo(hidden))
    }
    @Test fun compoundMovesAsOneAndRetainsSourceIdentity(){
        val p=project()
        val grouped=p.createCompound(listOf("a","b"),"Intro")!!
        assertEquals(listOf("a","b"),grouped.validCompounds().single().members)
        assertNull(grouped.createCompound(listOf("b","c"),"Invalid"))
        val moved=grouped.moveMainUnit("a",3)
        assertEquals(listOf("c","d","a","b"),moved.clips.map{it.id})
        val adjusted=moved.adjustCompound(moved.validCompounds().single(),2.0,.5f)!!
        assertEquals(2.0,adjusted.clips.last().speed,0.0)
        assertEquals(.5f,adjusted.clips.last().appearance.volume,0f)
        assertEquals(p,ProjectSnapshot.of(p).applyTo(adjusted))
    }
    @Test fun multicamMasterFollowsGroupStartAndRejectsIndividuallyEditedCut(){
        val p=project()
        val g=MulticamGroup(angles=listOf(MulticamAngle(p.clips[1]),MulticamAngle(p.clips[2])),
            cuts=listOf(MulticamCut(time=0.0,angleId="b"),MulticamCut(time=2.0,angleId="c")),masterAngleId="b")
        val replaced=g.replace(p,listOf("b","c"))!!
        val cue=g.masterCue(replaced)!!
        assertEquals(4.0,cue.start,1e-8)
        assertEquals(4.0,cue.duration,1e-8)
        assertEquals("b.mp4",cue.fileName)
        val changed=replaced.copy(clips=replaced.clips.map{if(it.id==g.cuts.first().id)it.copy(end=it.end-.1)else it})
        assertNull(g.masterCue(changed))
    }
    @Test fun stabilizationSmoothsAlternatingMotionAndInterpolates(){
        val times=listOf(0.0,.1,.2,.3,.4)
        val steps=listOf(0f to 0f,.05f to 0f,-.05f to 0f,.05f to 0f,-.05f to 0f)
        val s=stabilizationFromMotion(times,steps,2)
        assertEquals(5,s.points.size)
        assertTrue(s.points[1].x<0)
        assertTrue(s.points[2].x>0)
        assertEquals(0f,s.copy(strength=0f).offset(.15).first,1e-6f)
        assertTrue(s.zoom in 1f..1.3f)
    }
    @Test fun verticalDropMovesTimeAndLaneInOneTransaction(){
        val a=TextOverlay(id="a1",text="A",start=1.0,end=4.0)
        val b=TextOverlay(id="b1",text="B",start=3.0,end=6.0)
        val p=project().copy(overlays=listOf(a,b))
        val target=p.trackId(a.id)!!
        val updated=p.dragLaneItem(b.id,target,-1.0)
        assertEquals(target,updated.trackId(b.id))
        assertNotEquals(target,updated.trackId(a.id))
        assertEquals(2.0,updated.overlays.last().start,1e-6)
        assertEquals(a,updated.overlays.first())
        assertEquals(p,ProjectSnapshot.of(p).applyTo(updated))
        val hidden=p.updateTrack(target,TrackState(hidden=true))
        assertEquals(hidden,hidden.dragLaneItem(b.id,target,-1.0))
        val locked=p.updateTrack(target,TrackState(locked=true))
        assertEquals(locked,locked.dragLaneItem(b.id,target,-1.0))
    }
    @Test fun lockedAssignmentCannotBeChangedDirectly(){
        val a=TextOverlay(id="a1",text="A",start=2.0,end=4.0)
        val p=project().copy(overlays=listOf(a)).updateTrack("text:0",TrackState(locked=true))
        val illegal=p.copy(tracks=p.tracks.copy(assignments=mapOf(a.id to "text:1")))
        assertFalse(p.permitsTrackEdit(illegal))
    }
}
