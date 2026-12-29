package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class TimelineClipEditingTest {
    @Test fun compoundTrimCrossesMemberBoundaryAndRetainsSourceOffsets(){
        val a=EditClip(id="a",fileName="a.mp4",end=4.0,sourceDuration=4.0)
        val b=EditClip(id="b",fileName="b.mp4",start=2.0,end=8.0,sourceDuration=8.0,speed=.5)
        val c=EditClip(id="c",fileName="c.mp4",end=2.0,sourceDuration=2.0)
        val group=CompoundGroup(id="g",name="group",members=listOf(a.id,b.id))
        val project=EditProject(createdAt="2026-12-29",clips=listOf(a,b,c),compoundGroups=listOf(group))
        assertEquals(listOf(0.0,4.0),project.compoundTrimAnchors(group,true))
        assertEquals(listOf(-12.0,0.0),project.compoundTrimAnchors(group,false))
        val plan=project.trimCompoundEdge(group,true,6.0)!!
        assertEquals(listOf("b","c"),plan.project.clips.map{it.id})
        assertEquals(3.0,plan.edgeClip.start,1e-8)
        assertEquals(10.0,plan.duration,1e-8)
        assertTrue(plan.project.compoundGroups.isEmpty())
        assertEquals(4.0,project.trimCompoundEdge(group,false,-12.0)!!.duration,1e-8)
        assertEquals(project,project.trimCompoundEdge(group,true,0.0)!!.project)
    }

    @Test fun trimHandlesSnapToSourceAndMainBoundaries() {
        val a=EditClip(id="a",fileName="a.mp4",start=1.0,end=3.0,sourceDuration=4.0,speed=.5)
        val b=EditClip(id="b",fileName="b.mp4",end=6.0,sourceDuration=6.0)
        val text=TextOverlay(id="text",text="caption",start=1.0,end=3.0)
        val project=EditProject(createdAt="2026-12-28",clips=listOf(a,b),overlays=listOf(text))
        assertEquals(listOf(0.0,4.0,10.0),project.mainTrimBoundaries())
        assertEquals(-2.0,mainTrimSnapAnchors(a,true).single(),1e-8)
        assertEquals(2.0,mainTrimSnapAnchors(a,false).single(),1e-8)
        val limits=project.layerTrimLimits(text.id,false)!!
        val anchors=trimAnchors(project.mainTrimBoundaries(),limits)
        assertEquals(listOf(4.0,10.0),anchors)
        for(pps in listOf(25.0,100.0,400.0)) {
            val snap=TimelineSnapLatch()
            assertEquals(4.0,snap.resolve(4-3/pps,anchors,1/pps,1f,20f,SnapStrength.WEAK),1e-8)
            assertEquals(4.0,snap.resolve(4+7/pps,anchors,1/pps,1f,20f,SnapStrength.WEAK),1e-8)
            assertEquals(4+15/pps,snap.resolve(4+15/pps,anchors,1/pps,1f,20f,SnapStrength.WEAK),1e-8)
            assertEquals(10-2/pps,snap.resolve(10-2/pps,anchors,1/pps,1f,900f,SnapStrength.WEAK),1e-8)
        }
        val atBoundary=project.trimLayerTimelineEdge(text.id,false,4.0)
        assertEquals(4.0,atBoundary.overlays.single().end,1e-8)
        assertEquals(1.0,atBoundary.overlays.single().start,1e-8)
        assertEquals(project.clips,atBoundary.clips)
        assertEquals(0.0,atBoundary.trimLayerTimelineEdge(text.id,true,0.0).overlays.single().start,1e-8)
        assertEquals(4.0,canonicalTrimEdge(4.00000001,listOf(4.0)),1e-12)
        val locked=project.updateTrack(project.trackId(text.id)!!,TrackState(locked=true))
        assertEquals(locked,locked.trimLayerTimelineEdge(text.id,false,4.0))
    }

    @Test fun ultraSlowFreezeCaptureAndLayerSnap() {
        val clip=EditClip(id="a",fileName="a.mp4",end=.5,sourceDuration=.5,speed=.1)
        assertEquals(5.0,clip.duration,1e-6)
        val project=EditProject(createdAt="2026-12-28",clips=listOf(clip))
        val frozen=project.insertFreeze("a",.2,"still.png",60.0)!!
        assertEquals(65.0,frozen.duration,1e-5)
        assertTrue(frozen.clips[1].isImage)
        assertEquals(.2,frozen.clips[2].start,1e-7)
        val still=EditClip(fileName="capture.png",end=3.0,sourceDuration=3.0,isImage=true)
        val captured=project.insertStillAtCursor(2.0,still)!!
        assertEquals(8.0,captured.duration,1e-5)
        assertEquals(still.id,captured.clips[1].id)
        val latch=TimelineSnapLatch()
        val anchors=layerCursorAnchors(5.0,2.0,10.0)
        assertEquals(listOf(5.0,3.0),anchors)
        assertEquals(3.0,latch.resolve(3.03,anchors,.01,1f,10f,SnapStrength.WEAK),1e-8)
        assertEquals(3.0,latch.resolve(3.07,anchors,.01,1f,10f,SnapStrength.WEAK),1e-8)
        assertEquals(3.2,latch.resolve(3.2,anchors,.01,1f,10f,SnapStrength.WEAK),1e-8)
        assertEquals(5.01,latch.resolve(5.01,anchors,.01,1f,900f,SnapStrength.WEAK),1e-8)
        assertEquals(5.01,latch.resolve(5.01,anchors,.01,1f,0f,SnapStrength.WEAK),1e-8)
        assertEquals(5.0,latch.resolve(5.01,anchors,.01,1f,10f,SnapStrength.WEAK),1e-8)
    }
    @Test fun splitFrontRemovalPreservesSourceAndSelectsSurvivingMiddleClip() {
        val a=EditClip(id="a",fileName="a.mp4",end=3.0004,sourceDuration=3.0004,
            appearance=ClipAppearance(transition="dissolve",transitionTarget="b1",transitionBefore=.1,transitionAfter=.1))
        val source=OriginalVideoSource("content://source",null,"device",100,100,"b.mp4")
        val b=EditClip(id="b1",fileName="b.mp4",end=10.0,sourceDuration=10.0,originalVideoSource=source)
        val left=b.copy(end=4.0,splitFragment=true)
        val right=b.copy(id="b2",start=4.0,splitFragment=true)
        val c=EditClip(id="c",fileName="c.mp4",end=5.0,sourceDuration=5.0)
        val project=EditProject(createdAt="2026-12-27",clips=listOf(a,left,right,c))
        val plan=removeMainClip(project,left.id)!!
        assertEquals(listOf("a","b2","c"),plan.project.clips.map{it.id})
        assertEquals(right,plan.project.clips[1])
        assertEquals("b2",plan.nextId)
        assertEquals(a.duration,plan.time,1e-9)
        assertEquals("none",plan.project.clips[0].appearance.transition)
        val location=MainClipIndex(plan.project.clips).locate(plan.time)!!
        assertEquals("b2",location.clip.id)
        assertEquals(4.0,location.source,1e-9)
        assertEquals(3001L,PreviewSeekPolicy.clipFramePosition(plan.time,plan.project.duration,plan.time))
        assertEquals(14.0004,plan.project.duration,1e-8)
        assertTrue(left.suppressOriginalDeletionForFragment)
        assertTrue(right.suppressOriginalDeletionForFragment)
        assertTrue(right.copy(start=0.0,end=10.0).suppressOriginalDeletionForFragment)
        assertTrue(left.copy(splitFragment=false).suppressOriginalDeletionForFragment)
        assertTrue(right.copy(splitFragment=false).suppressOriginalDeletionForFragment)
        assertFalse(b.suppressOriginalDeletionForFragment)
        assertEquals(source,right.originalVideoSource)
        assertNull(removeMainClip(project.copy(clips=listOf(b)),b.id))
    }

    @Test fun nearestKeyUsesHalfFrameInProjectTime() {
        assertEquals(1.0, nearestWorkspaceKey(listOf(1.0, 2.0), 1.012)!!, 1e-9)
        assertNull(nearestWorkspaceKey(listOf(1.0), 1.020))
        assertNull(nearestWorkspaceKey(listOf(Double.NaN), 1.0))
        assertEquals(2.0, nearestWorkspaceKey(listOf(1.0, 2.0), 2.0)!!, 1e-9)
    }
    @Test fun trimRetainsIdentityAndMapsSpeed() {
        val clip=EditClip(id="a",fileName="a.mp4",start=2.0,end=8.0,sourceDuration=10.0,speed=2.0)
        val head=trimTimelineEdge(clip,true,.5)
        assertEquals(3.0,head.start,1e-8)
        assertEquals(clip.id,head.id)
        assertEquals(clip.end,head.end,1e-8)
        assertEquals(1.0,trimTimelineEdge(clip,true,-.5).start,1e-8)
        assertEquals(7.0,trimTimelineEdge(clip,false,-.5).end,1e-8)
        assertEquals(10.0,trimTimelineEdge(clip,false,10.0).end,1e-8)
        assertEquals(0.0,trimTimelineEdge(clip,true,-10.0).start,1e-8)
        assertEquals(clip,trimTimelineEdge(clip,true,Double.NaN))
    }
    @Test fun fitRespectsViewportDensityAndZoomLimits() {
        assertEquals(.5f,fitTimelineZoom(300f,60f,10.0),1e-6f)
        assertEquals(.5f,fitTimelineZoom(900f,180f,10.0),1e-6f)
        assertEquals(.05f,fitTimelineZoom(300f,60f,10000.0),1e-6f)
        assertEquals(16f,fitTimelineZoom(300f,60f,.1),1e-6f)
        assertEquals(1f,fitTimelineZoom(300f,60f,0.0),1e-6f)
    }
}
