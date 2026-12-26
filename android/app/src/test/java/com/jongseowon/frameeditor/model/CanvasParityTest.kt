package com.jongseowon.frameeditor.model
import org.junit.Assert.*
import org.junit.Test
class CanvasParityTest {
    @Test fun ratiosAndUndo(){
        assertEquals(1920 to 1080,ProjectCanvasRatios.dimensions(1080,16.0/9))
        assertEquals(1080 to 1920,ProjectCanvasRatios.dimensions(1080,9.0/16))
        assertEquals("source",ProjectCanvasRatios.normalized("bad"))
        val p=EditProject(createdAt="2026",clips=emptyList(),canvasRatio="9:16")
        assertEquals("9:16",ProjectSnapshot.of(p).applyTo(p.copy(canvasRatio="1:1")).canvasRatio)
    }
    @Test fun customRatiosAreValidatedAndRetainAspectAtEncoderLimit(){
        assertEquals("7:5",ProjectCanvasRatios.normalized("007:005"))
        assertEquals(1.4,ProjectCanvasRatios.value("7:5")!!,1e-9)
        assertEquals("source",ProjectCanvasRatios.normalized("1:5"))
        assertEquals("source",ProjectCanvasRatios.normalized("0:0"))
        assertEquals("source",ProjectCanvasRatios.normalized("1001:1000"))
        assertEquals(7680 to 1920,ProjectCanvasRatios.dimensions(2160,4.0))
        assertEquals(1920 to 7680,ProjectCanvasRatios.dimensions(2160,.25))
    }
}
