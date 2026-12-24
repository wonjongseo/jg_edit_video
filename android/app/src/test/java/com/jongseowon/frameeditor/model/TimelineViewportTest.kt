package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class TimelineViewportTest {
    @Test fun gestureArbitrationDoesNotTurnScrollIntoReorder(){
        assertEquals(TimelineGestureIntent.PENDING,timelineGestureIntent(2f,1f,8f,900,500,true))
        assertEquals(TimelineGestureIntent.PAN,timelineGestureIntent(20f,2f,8f,100,500,true))
        assertEquals(TimelineGestureIntent.VERTICAL,timelineGestureIntent(2f,20f,8f,100,500,true))
        assertEquals(TimelineGestureIntent.HOLD,timelineGestureIntent(20f,2f,8f,600,500,true))
        assertEquals(TimelineGestureIntent.PAN,timelineGestureIntent(20f,2f,8f,600,500,false))
    }
    @Test fun nonOverlappingLayersShareRowsWithoutChangingInput(){
        val input=listOf(TimelineInterval("first",0.0,2.0),TimelineInterval("overlap",1.0,4.0),TimelineInterval("next",2.0,5.0))
        val rows=packTimelineRows(input)
        assertEquals(listOf("first","next"),rows[0].map{it.value})
        assertEquals(listOf("overlap"),rows[1].map{it.value})
        assertEquals(listOf("first","overlap","next"),input.map{it.value})
    }
    @Test fun allLanesShareTimeAndCenterAtEveryZoom() {
        for(scale in listOf(20.0,34.0,136.0)) {
            val v=TimelineViewport(600.0,scale,320.0,105.0)
            assertEquals(160.0,v.xAt(105.0),.000001)
            assertEquals(105.0,v.timeAt(160.0),.000001)
            assertEquals(v.xAt(105.0),v.slice(105.0,106.0)!!.left,.000001)
        }
    }
    @Test fun longClipIsClippedToViewportWithoutChangingTimeScale() {
        val v=TimelineViewport(3600.0,136.0,320.0,1800.0)
        val s=v.slice(0.0,3600.0)!!
        assertEquals(0.0,s.left,.000001)
        assertEquals(320.0,s.width,.000001)
        assertTrue(s.from<.5 && s.to>.5)
        assertNull(v.slice(0.0,5.0))
        assertEquals(2.0,TimelineViewport(10.0,40.0,200.0,0.0).timeAt(180.0),.000001)
    }
}
