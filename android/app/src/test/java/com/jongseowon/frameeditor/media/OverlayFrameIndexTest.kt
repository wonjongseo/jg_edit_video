package com.jongseowon.frameeditor.media

import com.jongseowon.frameeditor.model.*
import org.junit.Assert.*
import org.junit.Test

class OverlayFrameIndexTest {
    @Test fun sequentialAndReverseSeekMatchOriginalStackOrder() {
        val items = (0 until 1000).map { i ->
            TextOverlay(id="$i", text="$i", start=(i%50).toDouble(), end=(i%50)+1.5)
        }.reversed()
        val index = OverlayFrameIndex(items)
        val times = (0..210).map { it / 4.0 } + (210 downTo 0 step 3).map { it / 4.0 }
        for (time in times) assertEquals(items.filter { time >= it.start && time < it.end }, index.at(time))
    }

    @Test fun boundaryAndStableActiveList() {
        val a = TextOverlay(id="a", text="A", start=1.0, end=2.0)
        val b = TextOverlay(id="b", text="B", start=2.0, end=4.0)
        val index = OverlayFrameIndex(listOf(b, a, a.copy(id="empty", end=1.0)))
        assertTrue(index.at(0.0).isEmpty())
        val active = index.at(1.0)
        assertEquals(listOf(a), active)
        assertSame(active, index.at(1.5))
        assertEquals(listOf(b), index.at(2.0))
        assertTrue(index.at(4.0).isEmpty())
        assertEquals(listOf(a), index.at(1.2))
    }

    @Test fun binaryPoseLookupPreservesDuplicateKeyAndCopySemantics() {
        val a = TextPose(0f,0f)
        val b = TextPose(1f,1f)
        val c = TextPose(.5f,.5f)
        val item = TextOverlay(text="keys", keyframes=listOf(TextKeyframe(2.0,b),TextKeyframe(1.0,a),TextKeyframe(1.0,c)))
        assertEquals(a,item.poseAt(0.0))
        assertEquals(c,item.poseAt(1.0))
        assertEquals(.75f,item.poseAt(1.5).x,0f)
        assertEquals(b,item.poseAt(3.0))
        assertEquals(a,item.copy(keyframes=listOf(TextKeyframe(0.0,a))).poseAt(3.0))
    }
}
