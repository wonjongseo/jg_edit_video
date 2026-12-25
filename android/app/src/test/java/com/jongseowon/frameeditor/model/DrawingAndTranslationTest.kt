package com.jongseowon.frameeditor.model
import org.junit.Assert.*
import org.junit.Test
import kotlinx.coroutines.runBlocking
class DrawingAndTranslationTest {
    private val clip=EditClip(fileName="original.mp4",end=20.0,sourceDuration=20.0)
    private val drawing=TextOverlay(text="drawing",start=10.0,end=15.0,sticker=true,drawing=DrawingDocument(),
        keyframes=listOf(TextKeyframe(10.0,TextPose(.5f,.5f)),TextKeyframe(15.0,TextPose(.7f,.5f))))
    private val base=EditProject(createdAt="2026-12-25",clips=listOf(clip),overlays=listOf(drawing))
    @Test fun leadingTrimFollowsOriginalSceneAndKeys(){
        val item=base.copy(clips=listOf(clip.copy(start=5.0))).followDrawingFrames(base).overlays.single()
        assertEquals(5.0,item.start,.000001);assertEquals(10.0,item.end,.000001)
        assertEquals(listOf(5.0,10.0),item.keyframes.map{it.time})
        assertEquals(drawing.id,item.id);assertEquals(drawing.drawing,item.drawing)
    }
    @Test fun splitThenDeleteMovesDrawingButPureSplitDoesNot(){
        val first=clip.copy(end=5.0);val second=clip.copy(id="right",start=5.0)
        val split=base.copy(clips=listOf(first,second)).followDrawingFrames(base)
        assertEquals(base.overlays,split.overlays)
        val deleted=split.copy(clips=listOf(second)).followDrawingFrames(split)
        assertEquals(5.0,deleted.overlays.single().start,.000001)
        val speed=base.copy(clips=listOf(clip.copy(speed=2.0))).followDrawingFrames(base)
        assertEquals(5.0,speed.overlays.single().start,.000001);assertEquals(7.5,speed.overlays.single().end,.000001)
    }
    @Test fun reorderAndCompleteRemovalRespectStableClipIdentity(){
        val first=clip.copy(end=5.0);val second=clip.copy(id="right",start=5.0)
        val split=base.copy(clips=listOf(first,second)).followDrawingFrames(base)
        assertEquals(5.0,split.copy(clips=listOf(second,first)).followDrawingFrames(split).overlays.single().start,.000001)
        assertTrue(split.copy(clips=listOf(first)).followDrawingFrames(split).overlays.isEmpty())
    }

    @Test fun preservesExplicitBreaksAndBlankLines()=runBlocking {
        val calls=mutableListOf<String>()
        val result=SubtitleLineLayout.translate("\nfirst\r\n\nsecond\n"){calls+=it;"$it\ntranslated"}
        assertEquals("\nfirst translated\n\nsecond translated\n",result)
        assertEquals(listOf("first","second"),calls)
        assertEquals("one translated",SubtitleLineLayout.translate("one"){"one\ntranslated"})
        assertEquals(listOf("안녕~ ～ 〜！"),SubtitleLineLayout.lines("안녕~ ～ 〜！"))
        assertEquals("こんにちは 〜 ！",SubtitleLineLayout.singleLine("こんにちは\u2028〜\u2029！"))
        assertEquals(listOf("A","","B"),SubtitleLineLayout.lines("A\u0085\u000BB"))
        assertEquals("hi~ ～ 〜！",SubtitleLineLayout.translate("안녕~"){"hi~ ～ 〜！"})
    }
}
