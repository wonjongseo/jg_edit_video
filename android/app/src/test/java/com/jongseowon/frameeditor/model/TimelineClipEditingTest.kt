package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class TimelineClipEditingTest {
    @Test fun nearestKeyUsesHalfFrameInProjectTime() {
        assertEquals(1.0, nearestWorkspaceKey(listOf(1.0, 2.0), 1.012)!!, 1e-9)
        assertNull(nearestWorkspaceKey(listOf(1.0), 1.020))
        assertNull(nearestWorkspaceKey(listOf(Double.NaN), 1.0))
        assertEquals(2.0, nearestWorkspaceKey(listOf(1.0, 2.0), 2.0)!!, 1e-9)
    }
    @Test fun trimRetainsIdentityAndMapsSpeed() {
        val clip=EditClip(id="a",fileName="a.mp4",start=2.0,end=8.0,sourceDuration=10.0,speed=2.0)
        val head=trimTimelineEdge(clip,true,.5)
        assertEquals(3.0,head.start,1e-8)
        assertEquals(clip.id,head.id)
        assertEquals(clip.end,head.end,1e-8)
        assertEquals(1.0,trimTimelineEdge(clip,true,-.5).start,1e-8)
        assertEquals(7.0,trimTimelineEdge(clip,false,-.5).end,1e-8)
        assertEquals(10.0,trimTimelineEdge(clip,false,10.0).end,1e-8)
        assertEquals(0.0,trimTimelineEdge(clip,true,-10.0).start,1e-8)
        assertEquals(clip,trimTimelineEdge(clip,true,Double.NaN))
    }
    @Test fun fitRespectsViewportDensityAndZoomLimits() {
        assertEquals(.5f,fitTimelineZoom(300f,60f,10.0),1e-6f)
        assertEquals(.5f,fitTimelineZoom(900f,180f,10.0),1e-6f)
        assertEquals(.05f,fitTimelineZoom(300f,60f,10000.0),1e-6f)
        assertEquals(16f,fitTimelineZoom(300f,60f,.1),1e-6f)
        assertEquals(1f,fitTimelineZoom(300f,60f,0.0),1e-6f)
    }
}
