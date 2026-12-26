package com.jongseowon.frameeditor.model
import org.junit.Assert.*
import org.junit.Test
class PipEditingTest{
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
