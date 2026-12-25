package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class LinkedSourceAudioTest {
    @Test fun linkedAudioFollowsVideoTimeAndSkipsImagesSilentAndDetachedClips() {
        val first = EditClip(id="a", fileName="a.mp4", start=2.0, end=6.0, speed=2.0, sourceDuration=8.0)
        val image = EditClip(id="image", fileName="photo.jpg", end=3.0, sourceDuration=3.0, isImage=true)
        val silent = EditClip(id="silent", fileName="silent.mp4", end=1.0, sourceDuration=1.0)
        val detached = first.copy(id="detached", originalAudioDetached=true)
        val last = first.copy(id="last", speed=1.0)
        val spans = linkedSourceAudioSpans(listOf(first,image,silent,detached,last)) { it.id != "silent" }
        assertEquals(listOf("original:a","original:last"), spans.map { it.id })
        assertEquals(0.0, spans[0].start, 1e-6)
        assertEquals(2.0, spans[0].end, 1e-6)
        assertEquals(8.0, spans[1].start, 1e-6)
        assertEquals(12.0, spans[1].end, 1e-6)
        assertEquals(.5, spans[0].sourceFraction(.5), 1e-6)
        assertEquals(0.0, spans[0].sourceFraction(-1.0), 1e-6)
        assertEquals(1.0, spans[0].sourceFraction(2.0), 1e-6)
        assertEquals("original:last", linkedSourceAudioSpans(listOf(last,first)) { true }.first().id)
    }

    @Test fun undoAndSplitPreserveDesignAndOriginalAudioState() {
        val clip=EditClip(fileName="a.mp4", end=4.0, sourceDuration=4.0)
        val design=TextDesign(background=0xFF123456L,lineSpacing=5f,outlineWidth=2f,shadowRadius=3f,bold=false,italic=true)
        val text=TextOverlay(text="Test",start=0.0,end=4.0,design=design)
        val project=EditProject(createdAt="2026-12-25",clips=listOf(clip),overlays=listOf(text))
        val detached=project.copy(clips=listOf(clip.copy(originalAudioDetached=true)))
        assertTrue(linkedSourceAudioSpans(detached.clips){true}.isEmpty())
        assertFalse(ProjectSnapshot.of(project).applyTo(detached).clips.single().originalAudioDetached)
        val split=requireNotNull(text.splitAt(2.0))
        assertEquals(design,split.first.design)
        assertEquals(design,split.second.design)
        assertEquals(design,ProjectSnapshot.of(project).applyTo(project.copy(overlays=emptyList())).overlays.single().design)
    }
}
