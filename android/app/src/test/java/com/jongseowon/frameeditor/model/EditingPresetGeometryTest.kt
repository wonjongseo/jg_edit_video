package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class EditingPresetGeometryTest {
    @Test fun layoutKeepsSourcesAndUsesCommonRange() {
        val a = EditClip(fileName = "a.mov", sourceDuration = 8.0, end = 8.0)
        val b = EditClip(fileName = "b.mov", sourceDuration = 3.0, end = 3.0)
        val layers = requireNotNull(VideoLayoutPreset.SIDE_BY_SIDE.plan(listOf(a, b), 4.0, 20.0))
        assertEquals(listOf(4.0, 4.0), layers.map { it.start })
        assertEquals(listOf(3.0, 3.0), layers.map { it.clip.duration })
        assertEquals(listOf(0.25, 0.75), layers.map { it.cell?.x })
        assertTrue(layers.all { it.muted })
        assertEquals(8.0, a.end, 0.0)
        assertNull(VideoLayoutPreset.GRID.plan(listOf(a, b), 0.0, 10.0))
        assertNull(VideoLayoutPreset.SIDE_BY_SIDE.plan(listOf(a, b), 20.0, 20.0))
        assertEquals(2, requireNotNull(VideoLayoutPreset.FREE.plan(listOf(a, b), 1.0, 6.0)).size)
    }

    @Test fun fourCellGeometryCorrectAcrossAspectRatios() {
        val sources = listOf(LayoutCell.Size(1920.0, 1080.0), LayoutCell.Size(1080.0, 1920.0))
        for (canvas in sources) {
            VideoLayoutPreset.GRID.cells.forEachIndexed { index, cell ->
                val box = requireNotNull(cell.fittedSize(canvas, sources[index % 2]))
                assertEquals(canvas.width / 2, box.width, 0.001)
                assertEquals(canvas.height / 2, box.height, 0.001)
            }
        }
    }

    @Test fun panZoomUsesSourceRangeAndHoldsEndpoints() {
        val clip = EditClip(fileName = "a.mov", start = 10.0, end = 20.0, speed = 2.0, sourceDuration = 20.0)
        val settings = PanZoomSettings(0.2, 0.8)
        val range = settings.sourceRange(clip)
        assertEquals(12.0, range.start, 0.00001)
        assertEquals(18.0, range.endInclusive, 0.00001)
        assertEquals(1.0, settings.poseAtSourceTime(10.0, clip).scale, 0.00001)
        assertEquals(1.4, settings.poseAtSourceTime(15.0, clip).scale, 0.00001)
        assertEquals(1.8, settings.poseAtSourceTime(20.0, clip).scale, 0.00001)
    }
}
