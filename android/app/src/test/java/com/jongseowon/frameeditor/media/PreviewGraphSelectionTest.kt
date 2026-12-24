package com.jongseowon.frameeditor.media
import com.jongseowon.frameeditor.model.*
import org.junit.Assert.*
import org.junit.Test
class PreviewGraphSelectionTest {
    private val a=EditClip(fileName="a.mp4",end=3.0,sourceDuration=3.0)
    private val b=EditClip(fileName="b.mp4",end=3.0,sourceDuration=3.0)
    private val base=EditProject(createdAt="2026-12-24",clips=listOf(a,b))
    @Test fun sequentialVideoAndAudioUseSingleVideoInput(){
        assertFalse(needsMultiplePreviewInputs(base))
        assertFalse(needsMultiplePreviewInputs(base.copy(audio=listOf(AudioLayer(fileName="a.m4a",name="a",sourceDuration=3.0)))))
        assertFalse(needsMultiplePreviewInputs(base.copy(clips=listOf(a.copy(appearance=a.appearance.copy(animationIn="fade"))))))
    }
    @Test fun overlappingVisualsRequireCompositor(){
        assertTrue(needsMultiplePreviewInputs(base.copy(videoLayers=listOf(VideoLayer(clip=b,start=1.0)))))
        assertTrue(needsMultiplePreviewInputs(base.copy(clips=listOf(a.copy(appearance=a.appearance.copy(transition="dissolve")),b))))
        assertTrue(needsMultiplePreviewInputs(base.copy(clips=listOf(a,b.copy(appearance=b.appearance.copy(animationIn="fade"))))))
    }
}
