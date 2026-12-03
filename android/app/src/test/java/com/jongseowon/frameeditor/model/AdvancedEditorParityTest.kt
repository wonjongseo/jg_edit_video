package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class AdvancedEditorParityTest {
    @Test fun videoToolIndicatorsReflectCommittedValuesAndDefaults() {
        val original = EditClip(fileName = "video.mp4", end = 10.0, sourceDuration = 10.0)
        val tools = listOf("속도", "효과", "애니메이션", "화면전환", "마스크", "Pan & Zoom", "키프레임")
        assertFalse(tools.any { original.isToolApplied(it) })
        val edited = original.copy(speed = 2.0, appearance = original.appearance.copy(
            volume = 0.5f, animationIn = "fade", transition = "dissolve", mask = "circle",
            panZoomStart = 0.0, panZoomEnd = 3.0, keys = listOf(ClipMotionKey(0.0))))
        assertTrue(tools.all { edited.isToolApplied(it) })
        val restored = edited.copy(speed = 1.0, appearance = ClipAppearance())
        assertFalse(tools.any { restored.isToolApplied(it) })
        assertFalse(edited.isToolApplied("삭제"))
        assertFalse(edited.isToolApplied("편집"))
    }

    @Test fun expandedCatalogHasRealAnimationSamples() {
        assertEquals(14,ClipAnimationCatalog.starts.size-1)
        assertEquals(10,ClipAnimationCatalog.ends.size-1)
        assertEquals(8,ClipAnimationCatalog.loops.size-1)
        val neutral = ClipAnimationSample()
        for ((id,_) in ClipAnimationCatalog.starts.drop(1)) {
            assertTrue(id,(0..20).any { ClipAnimationCatalog.sample(id,"none","none",1.0,6.0,it/20.0) != neutral })
        }
        for ((id,_) in ClipAnimationCatalog.ends.drop(1)) {
            assertTrue(id,(0..20).any { ClipAnimationCatalog.sample("none",id,"none",1.0,6.0,5+it/20.0) != neutral })
        }
        for ((id,_) in ClipAnimationCatalog.loops.drop(1)) {
            assertTrue(id,(0..20).any { ClipAnimationCatalog.sample("none","none",id,1.0,6.0,it/20.0) != neutral })
        }
    }
    @Test fun curveControlsAndPoseEvaluationAreConsistent() {
        val original = ClipAppearance().withKey(0.0,ClipPose()).withKey(4.0,ClipPose(x=1f,anchorX=1f))
        val eased = original.withCurve(0.0,"easeIn")
        assertEquals(.25f,eased.poseAt(2.0).x,.0001f)
        assertEquals(.625f,eased.poseAt(2.0).anchorX,.0001f)
        assertEquals(eased,eased.withCurve(4.0,"easeOut"))
        val pasted = eased.withKey(3.0,eased.poseAt(2.0))
        assertEquals(eased.poseAt(2.0),pasted.poseAt(3.0))
        assertEquals("easeIn",pasted.keys.first().easing)
        assertEquals("easeIn",eased.withKey(0.0,ClipPose(scale=2f)).keys.first().easing)
        for (id in listOf("linear","easeIn","easeOut","easeInOut")) {
            val p = ClipMotionCurves.cubicControls(id)!!
            val custom = "bezier:" + p.joinToString(",")
            for (i in 0..20) assertEquals(ClipMotionCurves.progress(id,i/20.0),ClipMotionCurves.progress(custom,i/20.0),.00002)
        }
        assertNull(ClipMotionCurves.cubicControls("bounce"))
        assertNull(ClipMotionCurves.cubicControls("elastic"))
    }
    private val clip = EditClip(fileName = "a.mp4", end = 18.0, sourceDuration = 18.0)
    private val project = EditProject(createdAt = "test", clips = listOf(clip))
    @Test fun tenXSpeedPreservesSourceCursor() {
        val before = MainClipIndex(project.clips).locate(9.0)!!
        val after = MainClipIndex(listOf(clip.copy(speed = 10.0)))
        assertEquals(1.8, after.duration, 1e-8)
        assertEquals(.9, after.global(before.clip.id, before.source)!!, 1e-8)
    }
    @Test fun panZoomReplacesABAndInterpolates() {
        val appearance = ClipAppearance().panZoom(2.0, 12.0, ClipPose(), ClipPose(scale = 2f))
            .panZoom(8.0, 16.0, ClipPose(), ClipPose(scale = 3f))
        assertEquals(listOf(8.0, 16.0), appearance.keys.map { it.sourceTime })
        assertEquals(2f, appearance.poseAt(12.0).scale, .0001f)
        assertEquals(1f, appearance.poseAt(4.0).scale, .0001f)
    }
    @Test fun panZoomRetainsUnrelatedKeys() {
        val manual = ClipAppearance().withKey(1.0, ClipPose(rotation = 20f))
        val updated = manual.panZoom(3.0, 6.0, ClipPose(), ClipPose(scale = 2f)).panZoom(4.0, 8.0, ClipPose(), ClipPose(scale = 3f))
        assertEquals(listOf(1.0, 4.0, 8.0), updated.keys.map { it.sourceTime })
        assertEquals(20f, updated.poseAt(1.0).rotation, 1e-8f)
    }
    @Test fun snapDependsOnDensityAndSpeedAndPreference() {
        assertEquals(5.0, snapTimelineTime(4.95, listOf(5.0), .01, 2f, 30f, SnapStrength.NORMAL), 1e-8)
        assertEquals(4.95, snapTimelineTime(4.95, listOf(5.0), .01, 2f, 1000f, SnapStrength.NORMAL), 1e-8)
        assertEquals(4.95, snapTimelineTime(4.95, listOf(5.0), .01, 2f, 30f, SnapStrength.OFF), 1e-8)
    }
    @Test fun audioDuplicateGoesBetweenSplitPieces() {
        val left = AudioLayer(fileName = "a.m4a", name = "a", sourceDuration = 8.0, sourceEnd = 4.0)
        val right = left.copy(id = "right", sourceStart = 4.0, sourceEnd = 8.0, start = 4.0)
        val result = project.copy(audio = listOf(left, right)).duplicateAudio(left.id).audio
        assertEquals(3, result.size)
        assertEquals(listOf(0.0, 4.0, 8.0), result.map { it.start })
        assertEquals(right.id, result.last().id)
        assertEquals(left.sourceStart, result[1].sourceStart, 1e-8)
    }
    @Test fun allLayerHistoryAndStickerScale() {
        val item = TextOverlay(text = "sticker", imageFile = "a.png")
        assertEquals(8f, item.resizedFromCorner(8f, 1.0).poseAt(1.0).scale, 1e-8f)
        val modified = project.copy(overlays = listOf(item), audio = listOf(AudioLayer(fileName = "a.m4a", name = "a", sourceDuration = 3.0)),
            videoLayers = listOf(VideoLayer(clip = clip, start = 0.0)), exportOptions = ExportOptions(2160,60,45))
        assertEquals(modified, ProjectSnapshot.of(modified).applyTo(project))
        assertEquals(project, ProjectSnapshot.of(project).applyTo(modified))
        assertEquals(modified, ProjectSnapshot(project.clips, null).applyTo(modified))
    }
}
