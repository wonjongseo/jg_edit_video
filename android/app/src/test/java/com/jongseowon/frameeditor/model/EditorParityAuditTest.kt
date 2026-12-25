package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class EditorParityAuditTest {
    private fun project(clip:EditClip)=EditProject(createdAt="2026-12-25",clips=listOf(clip))
    @Test fun reconnectTransfersGainAndRemovesOnlyOwnedTrack(){
        val c=EditClip(id="v",fileName="v.mp4",start=1.0,end=5.0,sourceDuration=8.0,originalAudioDetached=true)
        val cue=AudioLayer(id="a",fileName=c.fileName,name="original",sourceDuration=8.0,sourceStart=1.0,sourceEnd=5.0,start=0.0,
            volume=.6f,fadeIn=.2,gainKeys=listOf(AudioGainKey(2.0,.3f)),originalClipId=c.id)
        val unrelated=cue.copy(id="music",originalClipId="else")
        val p=project(c).copy(audio=listOf(cue,unrelated))
        val next=p.reconnectOriginalAudio(cue.id)!!
        assertFalse(next.clips.single().originalAudioDetached)
        assertEquals(.6f,next.clips.single().appearance.volume,1e-6f)
        assertEquals(cue.gainKeys,next.clips.single().appearance.originalGainKeys)
        assertEquals(listOf(unrelated),next.audio)
        assertNull(p.copy(audio=listOf(cue.copy(start=.5))).reconnectOriginalAudio(cue.id))
        assertNull(p.copy(audio=listOf(cue,cue.copy(id="duplicate"))).reconnectOriginalAudio(cue.id))
        assertEquals(p,ProjectSnapshot.of(p).applyTo(next))
    }
    @Test fun legacyReconnectRejectsAmbiguousSource(){
        val c=EditClip(id="v",fileName="v.mp4",end=4.0,sourceDuration=4.0,originalAudioDetached=true)
        val cue=AudioLayer(id="a",fileName=c.fileName,name="original",sourceDuration=4.0)
        val p=project(c).copy(audio=listOf(cue))
        assertNotNull(p.reconnectOriginalAudio(cue.id))
        assertNull(p.copy(audio=listOf(cue,cue.copy(id="b"))).reconnectOriginalAudio(cue.id))
    }
    @Test fun cropAndOpacityAreBoundedAndInterpolate(){
        val c=ClipCrop(-1f,.95f,4f,0f).normalized()
        assertEquals(0f,c.left,0f);assertEquals(1f,c.right,0f);assertEquals(1f,c.bottom,1e-6f)
        val a=ClipAppearance().withChannel(0.0,ClipMotionChannel.OPACITY,0f).withChannel(2.0,ClipMotionChannel.OPACITY,1f)
        assertEquals(.5f,a.poseAt(1.0).opacity,1e-6f)
        assertEquals(1f,a.withChannel(2.0,ClipMotionChannel.OPACITY,3f).poseAt(2.0).opacity,1e-6f)
    }
    @Test fun defaultTextPositionAndTemplateRoundTripWithUndo(){
        val c=EditClip(id="v",fileName="v.mp4",end=4.0,sourceDuration=4.0)
        val text=TextOverlay(text="x",start=0.0,end=2.0,keyframes=listOf(TextKeyframe(1.0,TextPose(.6f,.5f))))
        val p=project(c).copy(overlays=listOf(text),defaultTextPosition=TextPosition(.5f,.8f))
        val updated=FrameProjectTemplate.catalog.first{it.id=="vlog"}.apply(p,true)
        assertEquals("vlog",updated.recentTemplateId)
        assertEquals("16:9",updated.canvasRatio)
        assertEquals("grade_sunlit",updated.clips.single().appearance.filter)
        assertEquals(p.clips.map{it.fileName},updated.clips.map{it.fileName})
        assertEquals(text,updated.overlays.first())
        assertEquals(p,ProjectSnapshot.of(p).applyTo(updated))
        assertEquals(.8f,text.withBasePosition(.7f,.5f).keyframes.single().pose.x,1e-6f)
    }
    @Test fun nearEosRestartsEvenBeforePlayerCallback(){
        assertTrue(PreviewSeekPolicy.shouldRestart(2.97,3.0,false))
        assertTrue(PreviewSeekPolicy.shouldRestart(1.0,3.0,true))
        assertFalse(PreviewSeekPolicy.shouldRestart(2.8,3.0,false))
        assertFalse(PreviewSeekPolicy.shouldRestart(0.0,3.0,false))
    }
}
