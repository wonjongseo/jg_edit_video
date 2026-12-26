package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class AdvancedEditorParityTest {
    @Test fun videoToolIndicatorsReflectCommittedValuesAndDefaults() {
        val original = EditClip(fileName = "video.mp4", end = 10.0, sourceDuration = 10.0)
        val tools = listOf("속도", "효과", "음량", "애니메이션", "화면전환", "마스크", "Pan & Zoom", "키프레임")
        assertFalse(tools.any { original.isToolApplied(it) })
        val edited = original.copy(speed = 2.0, appearance = original.appearance.copy(
            brightness = .25f, volume = 0.5f, animationIn = "fade", transition = "dissolve", mask = "circle",
            panZoomStart = 0.0, panZoomEnd = 3.0, keys = listOf(ClipMotionKey(0.0))))
        assertTrue(tools.all { edited.isToolApplied(it) })
        val restored = edited.copy(speed = 1.0, appearance = ClipAppearance())
        assertFalse(tools.any { restored.isToolApplied(it) })
        assertFalse(edited.isToolApplied("삭제"))
        assertFalse(edited.isToolApplied("편집"))
        assertFalse(original.copy(appearance=ClipAppearance(volume=.5f)).isToolApplied("효과"))
    }

    @Test fun longMotionEvaluatorMatchesLinearReference() {
        val keys = (0..2000).map { ClipMotionKey(it.toDouble(),ClipPose(x=it/1000f)) }
        val evaluator = ClipMotionEvaluator(ClipPose(),keys.reversed())
        for (i in 0..10000) assertEquals(i/5000f,evaluator.poseAt(i/5.0).x,.00001f)
        assertEquals(0f,evaluator.poseAt(-1.0).x,0f)
        assertEquals(2f,evaluator.poseAt(3000.0).x,0f)
    }
    @Test fun positionsUseCanvasCenterAndKeepOffscreenPlacement() {
        val factors = ClipPositionCoordinates.fittedFactors(16f/9,9f/16)
        assertEquals(0f,ClipPositionCoordinates.displayX(0f,factors.first),0f)
        assertEquals(1.5f,ClipPositionCoordinates.displayX(ClipPositionCoordinates.storedX(1.5f,factors.first),factors.first),.00001f)
        assertEquals(-1.5f,ClipPositionCoordinates.displayY(ClipPositionCoordinates.storedY(-1.5f,factors.second),factors.second),.00001f)
        val partial = pipPlacement(1.05f,.5f,.4f)
        assertTrue(partial.visible)
        assertEquals(1.1f,partial.backgroundX-partial.overlayX*.4f,.0001f)
        assertFalse(pipPlacement(2f,.5f,.4f).visible)
    }
    @Test fun reverseSettingsAndTrimmedTimelineLength() {
        assertEquals(2160 to 3840,ReverseVideoSettings(3840,60).outputDimensions(2160,3840))
        assertEquals(3840 to 2160,ReverseVideoSettings(3840,60).outputDimensions(1280,720))
        assertEquals(1280 to 720,ReverseVideoSettings().outputDimensions(1280,720))
        assertEquals(ReverseVideoSettings(2048,50),ReverseVideoSettings(3840,60).retrySuggestion(1280,30.0))
        assertEquals(59.94,ReverseVideoSettings().outputFPS(59.94),0.0)
        assertEquals(60.0,ReverseVideoSettings(3840,60).outputFPS(30.0),0.0)
        val source = EditClip(fileName="source.mp4",start=2.0,end=10.0,sourceDuration=12.0,speed=2.0,
            appearance=ClipAppearance().withKey(2.0,ClipPose(x=0f)).withKey(10.0,ClipPose(x=1f)))
        val reversed = source.reversed("reversed.mp4",4.04)
        assertEquals(source.id,reversed.id)
        assertEquals(source.duration,reversed.duration,1e-9)
        assertEquals(1f,reversed.appearance.poseAt(0.0).x,0f)
        assertEquals(0f,reversed.appearance.poseAt(4.0).x,0f)
        assertTrue(reversed.isToolApplied("역재생"))
    }

    @Test fun mainDragUsesScrolledContentAndMovesMultipleNeighbors() {
        val layout = MainTimelineDragLayout(listOf(100f,300f,200f,90f),4f)
        assertEquals(0,layout.target(2,20f))
        assertEquals(3,layout.target(0,690f))
        assertEquals(0,layout.target(0,180f))
        assertEquals(-104f,layout.neighborOffset(0,3,2),0f)
        assertEquals(204f,layout.neighborOffset(2,0,0),0f)
        assertEquals(listOf(1,2),layout.visibleIndices(110f,430f).toList())
        val close = MainTimelineDragLayout.edgeScroll(10f,400f,1f,.016f)
        val edge = MainTimelineDragLayout.edgeScroll(0f,400f,1f,.016f)
        assertTrue(edge < close && close < 0f)
        assertEquals(-edge,MainTimelineDragLayout.edgeScroll(400f,400f,1f,.016f),.0001f)
        assertEquals(0f,MainTimelineDragLayout.edgeScroll(200f,400f,1f,.016f),0f)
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
    @Test fun audioDuplicatePreservesOtherRowsAndRejectsLinkedCollision() {
        val source = AudioLayer(id = "voice", fileName = "voice.m4a", name = "voice", sourceDuration = 2.0)
        val following = source.copy(id = "next", start = 3.0)
        val music = source.copy(id = "music", start = 3.0)
        val tracks = TimelineTracks(assignments = mapOf(
            source.id to "audio:0", following.id to "audio:0", music.id to "audio:1"
        ))
        val original = project.copy(audio = listOf(source, following, music), tracks = tracks)
        val duplicated = original.duplicateAudio(source.id)
        assertEquals(source.copy(id = duplicated.audio[1].id, start = 2.0), duplicated.audio[1])
        assertEquals("audio:0", duplicated.trackId(duplicated.audio[1].id))
        assertEquals(following.copy(start = 4.0), duplicated.audio[2])
        assertEquals(music, duplicated.audio[3])
        assertEquals("audio:1", duplicated.trackId(music.id))
        val linked = original.copy(audio = listOf(source, following.copy(originalClipId = "clip"), music))
        assertEquals(linked, linked.duplicateAudio(source.id))
        val locked = original.updateTrack("audio:0", TrackState(locked = true))
        assertEquals(locked, locked.duplicateAudio(source.id))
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
