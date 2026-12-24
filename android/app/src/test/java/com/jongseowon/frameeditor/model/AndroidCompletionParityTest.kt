package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class AndroidCompletionParityTest {
    @Test fun mosaicNormalizesAndInterpolatesSourceTime() {
        val b=MosaicBox(-10f,Float.NaN,2f,.4f).normalized()
        assertEquals(.5f,b.x,.001f);assertEquals(.5f,b.y,.001f);assertEquals(1f,b.width,.001f)
        val region=MosaicRegion(start=2.0,end=6.0).withKey(2.0,MosaicBox(.2f,.2f,.2f,.2f))
            .withKey(6.0,MosaicBox(.8f,.8f,.2f,.2f))
        assertEquals(.5f,region.evaluator().boxAt(4.0).x,.001f)
        assertFalse(region.activeAt(1.99));assertTrue(region.activeAt(4.0))
        val clip=EditClip(fileName="a.mp4",start=2.0,end=6.0,speed=2.0,sourceDuration=8.0,appearance=ClipAppearance(mosaicRegions=listOf(region)))
        val reverse=clip.reversed("b.mp4",2.0).appearance.mosaicRegions.single()
        assertEquals(.8f,reverse.evaluator().boxAt(0.0).x,.001f)
        assertEquals(.2f,reverse.evaluator().boxAt(2.0).x,.001f)
    }
    @Test fun drawingErasePreservesOtherStrokesAndSnapshot() {
        val stroke=DrawingStroke("pen",0xFFFFFFFF, .02f,1f,listOf(DrawingPoint(.2f,.2f),DrawingPoint(.8f,.2f)))
        val other=stroke.copy(points=listOf(DrawingPoint(.2f,.8f),DrawingPoint(.8f,.8f)))
        val doc=DrawingDocument().append(stroke).append(other)
        assertEquals(listOf(other),doc.erase(DrawingPoint(.5f,.2f),1f).strokes)
        assertEquals(2,doc.strokes.size)
        assertEquals(doc,doc.append(stroke.copy(points=emptyList())))
    }
    @Test fun overlaySplitKeepsBoundaryPose() {
        val overlay=TextOverlay(text="a",start=0.0,end=8.0,animationIn="fade",animationOut="fade")
            .withKey(0.0,TextPose(0f,.5f)).withKey(8.0,TextPose(1f,.5f))
        val (left,right)=requireNotNull(overlay.splitAt(4.0))
        assertEquals(overlay.id,left.id);assertNotEquals(left.id,right.id)
        assertEquals(left.end,right.start,.0001);assertEquals(left.poseAt(4.0),right.poseAt(4.0))
        assertEquals("none",left.animationOut);assertEquals("none",right.animationIn)
        assertNull(overlay.splitAt(8.0))
    }
    @Test fun audioSpeedPreservesSourceKeyTimesAndSplit() {
        val layer=AudioLayer(fileName="a.m4a",name="a",sourceDuration=10.0,sourceStart=2.0,sourceEnd=8.0,start=1.0,speed=2.0)
            .withGainKey(4.0,.5f)
        assertEquals(3.0,layer.duration,.0001);assertEquals(4.0,layer.sourceAt(2.0),.0001)
        val (left,right)=requireNotNull(layer.split(2.0))
        assertEquals(4.0,left.sourceEnd,.0001);assertEquals(left.sourceEnd,right.sourceStart,.0001)
        assertEquals(layer.duration,left.duration+right.duration,.0001)
        assertEquals(.5f,right.gainEvaluator().gainAt(4.0),.001f)
    }
    @Test fun appleGradesHaveUniqueStableIdsAndFiniteRecipes() {
        val entries=SharedColorGrades.entries
        assertEquals(100,entries.size);assertEquals(100,entries.map { it.id }.toSet().size)
        assertEquals(10,entries.map { it.category }.toSet().size)
        assertTrue(entries.all { it.recipe.size==8 && it.recipe.all { n -> n.isFinite() } })
        assertNull(SharedColorGrades.get("unknown"))
    }
}
