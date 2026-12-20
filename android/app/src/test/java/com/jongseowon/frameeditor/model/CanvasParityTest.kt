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
}
