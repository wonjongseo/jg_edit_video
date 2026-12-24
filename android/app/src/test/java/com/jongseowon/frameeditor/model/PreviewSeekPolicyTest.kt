package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class PreviewSeekPolicyTest {
    @Test fun scrubUsesLatestTargetOnly() {
        val q=PreviewSeekQueue()
        repeat(1000){q.offer(it.toLong())}
        assertTrue(q.hasPending)
        assertEquals(999L,q.take())
        assertNull(q.take())
        q.offer(24);q.clear();assertNull(q.take())
    }
    @Test fun endIsNotDecodedAsEosAndRestartRespectsRange() {
        assertEquals(2999L,PreviewSeekPolicy.framePosition(3.0,3.0))
        assertEquals(0L,PreviewSeekPolicy.framePosition(-1.0,3.0))
        assertEquals(0L,PreviewSeekPolicy.framePosition(Double.NaN,3.0))
        assertEquals(0.0,PreviewSeekPolicy.playStart(3.0,0.0,3.0),0.0)
        assertEquals(2.0,PreviewSeekPolicy.playStart(4.0,2.0,4.0),0.0)
        assertEquals(2.5,PreviewSeekPolicy.playStart(2.5,2.0,4.0),0.0)
        assertFalse(PreviewSeekPolicy.needsSeek(1000,1000))
        assertTrue(PreviewSeekPolicy.needsSeek(1000,1033))
    }
}
