package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class ProjectParityTest {
    @Test fun timelineUsesSpeedAndSelectsNextClipAtBoundary() {
        val first = EditClip(fileName = "a.mp4", start = 2.0, end = 12.0, speed = 2.0, sourceDuration = 12.0)
        val second = EditClip(fileName = "b.mp4", end = 6.0, sourceDuration = 6.0)
        val index = MainClipIndex(listOf(first, second))
        assertEquals(11.0, index.duration, 0.000001)
        assertEquals(first.id, index.locate(2.0)?.clip?.id)
        assertEquals(6.0, index.locate(2.0)!!.source, 0.000001)
        assertEquals(second.id, index.locate(5.0)?.clip?.id)
        assertEquals(7.0, index.global(second.id, 2.0)!!, 0.000001)
        assertEquals(6.0, index.locate(11.0)!!.source, 0.000001)
        assertNull(MainClipIndex(emptyList()).locate(0.0))
    }

    @Test fun timelineIndexFindsLongProjectWithoutScanningClips() {
        val clips = List(10_000) { EditClip(id = "clip-" + it, fileName = "a.mp4", end = 1.0, sourceDuration = 1.0) }
        val index = MainClipIndex(clips)
        assertEquals(clips[9999].id, index.locate(9999.5)!!.clip.id)
        assertEquals(0.5, index.locate(9999.5)!!.source, 0.000001)
    }

    @Test fun textKeyframesMoveWithLayerAndInterpolate() {
        val overlay = TextOverlay(text = "test", start = 2.0, end = 6.0)
            .withKey(2.0, TextPose(0f, 0.5f))
            .withKey(6.0, TextPose(1f, 0.5f, 2f, 90f, 0f))
        assertEquals(0.5f, overlay.poseAt(4.0).x, 0.0001f)
        assertEquals(1.5f, overlay.poseAt(4.0).scale, 0.0001f)
        val moved = overlay.moveBy(20.0, 10.0)
        assertEquals(6.0, moved.start, 0.000001)
        assertEquals(10.0, moved.end, 0.000001)
        assertEquals(listOf(6.0, 10.0), moved.keyframes.map { it.time })
        assertEquals(0.5f, moved.poseAt(8.0).x, 0.0001f)
    }

    @Test fun projectHistoryPreservesLegacyTextAndRestoresNewText() {
        val clip = EditClip(fileName = "a.mp4", end = 6.0, sourceDuration = 6.0)
        val project = EditProject(createdAt = "test", clips = listOf(clip))
        val modified = project.copy(overlays = listOf(TextOverlay(text = "hello")))
        assertEquals(modified.overlays, ProjectSnapshot(project.clips, null).applyTo(modified).overlays)
        assertEquals(emptyList<TextOverlay>(), ProjectSnapshot.of(project).applyTo(modified).overlays)
        assertEquals(modified.overlays, ProjectSnapshot.of(modified).applyTo(project).overlays)
    }

    @Test fun textSampleSuppressionDoesNotAlterStoredEffect() {
        val overlay = TextOverlay(text = "hello", start = 2.0, end = 5.0, animationIn = "fade")
        assertEquals(0f, overlay.animationPose(2.0).alpha, 0.0001f)
        assertEquals(1f, overlay.animationPose(2.0, suppress = true).alpha, 0.0001f)
        assertEquals("fade", overlay.animationIn)
    }

    @Test fun textCornerDragUsesAllRotatedDiagonals() {
        val centerX = 100f; val centerY = 100f
        for ((x, y) in listOf(120f to 60f, 120f to 140f, 80f to 60f, 80f to 140f)) {
            val corner = TextPreviewCorner(x, y, centerX, centerY)
            val dx = (x - centerX) / 2f; val dy = (y - centerY) / 2f
            assertEquals(1.5f, corner.resizeFactor(dx, dy, 12f), 0.0001f)
            assertEquals(0.5f, corner.resizeFactor(-dx, -dy, 12f), 0.0001f)
            assertEquals(1f, corner.resizeFactor(0f, 0f, 12f), 0.0001f)
        }
    }

    @Test fun textCornerScaleWithoutKeysPreservesTextAndPosition() {
        val item = TextOverlay(text = "FRAME", x = 0.3f, y = 0.6f, fontSize = 24f, style = "violet")
        val result = item.resizedFromCorner(1.5f, 1.0)
        assertEquals(1.5f, result.poseAt(1.0).scale, 0.0001f)
        assertEquals(item, result.copy(scale = item.scale))
        assertTrue(result.keyframes.isEmpty())
        assertEquals(item, item.resizedFromCorner(1f, 1.0))
        assertEquals(2f, item.resizedFromCorner(10f, 1.0).scale, 0.0001f)
        assertEquals(0.35f, item.resizedFromCorner(0.01f, 1.0).scale, 0.0001f)
    }

    @Test fun textCornerScaleOffsetsExistingKeysWithoutChangingOtherChannels() {
        val item = TextOverlay(text = "FRAME", start = 0.0, end = 4.0)
            .withKey(0.0, TextPose(0.3f, 0.4f, 0.8f, 45f, 0.5f))
            .withKey(4.0, TextPose(0.7f, 0.6f, 1.2f, 90f, 1f))
        val result = item.resizedFromCorner(1.5f, 2.0)
        assertEquals(1.5f, result.poseAt(2.0).scale, 0.0001f)
        assertEquals(item.keyframes.map { it.time }, result.keyframes.map { it.time })
        for ((original, updated) in item.keyframes.zip(result.keyframes)) {
            assertEquals(original.pose, updated.pose.copy(scale = original.pose.scale))
        }
        assertEquals(item, item.resizedFromCorner(1f, 2.0))
    }
}
