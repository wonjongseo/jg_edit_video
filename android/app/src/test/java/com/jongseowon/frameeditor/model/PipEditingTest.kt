package com.jongseowon.frameeditor.model
import org.junit.Assert.*
import org.junit.Test
class PipEditingTest{
    @Test fun placementKeysUseSourceTimeAndIndependentChannels(){
        val clip=EditClip(fileName="pip.mp4",start=2.0,end=6.0,sourceDuration=6.0,speed=2.0)
        val layer=VideoLayer(clip=clip,start=3.0,x=.2f,y=.7f,scale=.35f)
        assertEquals(layer,layer.editPlacementKey(3.0,ClipMotionChannel.X,.8f,false))
        val first=layer.editPlacementKey(3.0,ClipMotionChannel.X,.2f,true)
        val last=first.editPlacementKey(5.0,ClipMotionChannel.X,.8f,true)
        assertEquals(listOf(2.0,6.0),last.placementKeys.map{it.sourceTime})
        assertEquals(.5f,last.placementAppearance().poseAt(4.0).x,.001f)
        assertEquals(.7f,last.placementAppearance().poseAt(4.0).y,.001f)
        assertEquals(listOf(3.0,5.0),last.placementMarkerTimes())
        assertEquals(1,last.togglePlacementKey(3.0).placementKeys.size)
        assertEquals(layer,layer.togglePlacementKey(1.0))
        val p=EditProject(createdAt="now",clips=listOf(EditClip(fileName="main.mp4",end=8.0,sourceDuration=8.0)),videoLayers=listOf(last))
        val split=p.splitPip(last.id,4.0)!!.first.videoLayers
        assertTrue(split.all{it.placementKeys==last.placementKeys})
        assertEquals(.5f,split.last().placementAppearance().poseAt(split.last().clip.start).x,.001f)
    }
    @Test fun splitAndDuplicatePreserveSourceAndAudio(){
        val c=EditClip(id="pip-clip",fileName="pip.mp4",end=4.0,sourceDuration=4.0,speed=2.0,appearance=ClipAppearance(volume=.7f,fadeIn=.1,fadeOut=.2))
        val layer=VideoLayer(id="pip",clip=c,start=1.0,sourceAudioEnabled=true)
        val p=EditProject(createdAt="2026-12-26",clips=listOf(EditClip(fileName="main.mp4",end=6.0,sourceDuration=6.0)),videoLayers=listOf(layer))
        val (next,right)=p.splitPip(layer.id,2.0)!!
        assertEquals(2,next.videoLayers.size)
        assertEquals(2.0,next.videoLayers.first().clip.end,1e-6)
        assertEquals(2.0,next.videoLayers.last().clip.start,1e-6)
        assertEquals(2.0,next.videoLayers.last().start,1e-6)
        assertTrue(next.videoLayers.all{it.sourceAudioEnabled&&it.clip.fileName==c.fileName&&it.clip.appearance.volume==.7f})
        assertEquals(0.0,next.videoLayers.first().clip.appearance.fadeOut,0.0)
        assertEquals(0.0,next.videoLayers.last().clip.appearance.fadeIn,0.0)
        assertEquals(next.trackId("pip"),next.trackId(right))
        val (dup,id)=next.duplicatePip(right)!!
        assertEquals(3,dup.videoLayers.size)
        assertNotEquals(dup.trackId(right),dup.trackId(id))
        assertEquals(p.videoLayers,ProjectSnapshot.of(p).applyTo(dup).videoLayers)
        assertNull(p.splitPip("pip",1.01))
    }
}
