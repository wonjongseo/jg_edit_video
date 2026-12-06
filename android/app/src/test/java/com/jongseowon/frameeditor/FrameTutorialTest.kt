package com.jongseowon.frameeditor

import com.jongseowon.frameeditor.model.*
import org.junit.Assert.*
import org.junit.Test

class FrameTutorialTest {
    private val first = EditClip(fileName = "a.mp4", end = 3.0, sourceDuration = 3.0)
    private val second = EditClip(fileName = "b.mp4", end = 3.0, sourceDuration = 3.0)
    private val original = EditProject(createdAt = "test", clips = listOf(first, second))

    @Test fun onlyActualScrubSplitAndTextAdvanceBasic() {
        var progress = AndroidTutorialProgress(AndroidTutorialLesson.BASIC)
        assertEquals(progress, progress.observeSave(original))
        assertEquals(progress, progress.observeScrub(0.0, original))
        assertEquals(progress, progress.observeScrub(3.0, original))
        progress = progress.observeScrub(1.0, original)
        assertEquals(AndroidTutorialStep.SPLIT, progress.current)
        assertEquals(progress, progress.observeSave(original.copy(clips = listOf(first, first.copy(id = "duplicate"), second))))
        val split = original.copy(clips = listOf(first.copy(end = 1.0), first.copy(id = "split", start = 1.0), second))
        progress = progress.observeSave(split)
        assertEquals(AndroidTutorialStep.TEXT, progress.current)
        assertEquals(progress, progress.observeSave(split.copy(overlays = listOf(TextOverlay(text = " ")))))
        progress = progress.observeSave(split.copy(overlays = listOf(TextOverlay(text = "Practice"))))
        assertTrue(progress.complete)
        assertEquals(progress, progress.observeSave(split))
    }

    @Test fun speedAndMotionRequireSavedChanges() {
        val speed = AndroidTutorialProgress(AndroidTutorialLesson.SPEED)
        assertFalse(speed.observeSave(original).complete)
        assertTrue(speed.observeSave(original.copy(clips = listOf(first.copy(speed = 2.0), second))).complete)
        val motion = AndroidTutorialProgress(AndroidTutorialLesson.MOTION)
        val sameKeys = first.copy(appearance = ClipAppearance(keys = listOf(ClipMotionKey(0.5), ClipMotionKey(1.5))))
        assertFalse(motion.observeSave(original.copy(clips = listOf(sameKeys, second))).complete)
        val moved = first.copy(appearance = ClipAppearance(keys = listOf(ClipMotionKey(0.5), ClipMotionKey(1.5, ClipPose(x = .5f)))))
        assertTrue(motion.observeSave(original.copy(clips = listOf(moved, second))).complete)
        assertTrue(AndroidTutorialStep.SPLIT.highlights(AndroidToolbarTool.SPLIT))
        assertFalse(AndroidTutorialStep.SPLIT.highlights(AndroidToolbarTool.DUPLICATE))
        assertTrue(AndroidTutorialStep.KEYS.highlights(AndroidToolbarTool.KEYFRAMES))
    }
}
