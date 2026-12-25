package com.jongseowon.frameeditor.model

import org.junit.Assert.*
import org.junit.Test

class TimelineFilmstripTest {
    private fun cells(offset: Double, width: Double = 320.0, full: Double = 1200.0, duration: Double = 20.0) =
        TimelineFilmstrip.visible(duration, full, offset, width, 320.0, 1.0)

    @Test fun scrollingPreservesSamplesAndFullCellWidths() {
        val first = cells(100.0)
        val next = cells(101.0)
        assertTrue(first.isNotEmpty())
        for (cell in first) {
            val other = next.firstOrNull { it.index == cell.index } ?: continue
            assertEquals(cell.fraction, other.fraction, 0.0)
            assertEquals(cell.right - cell.left, other.right - other.left)
            assertEquals(cell.left - 1, other.left)
        }
        assertTrue(first.first().left < 0)
    }

    @Test fun partialCellsKeepOriginalExtentAndAdjacentPixelEdges() {
        val strip = cells(119.0)
        assertTrue(strip.first().left < 0)
        assertTrue(strip.last().right >= 320)
        for ((a, b) in strip.zipWithNext()) assertEquals(a.right, b.left)
    }

    @Test fun shortAndLongClipsAreBounded() {
        assertEquals(1, cells(0.0, full = 12.0, duration = .2).size)
        val long = cells(8_000_000.0, full = 12_000_000.0, duration = 200_000.0)
        assertTrue(long.isNotEmpty())
        assertTrue(long.size <= 8)
        assertTrue(cells(0.0, duration = Double.NaN).isEmpty())
        assertTrue(cells(1200.0).isEmpty())
    }

    @Test fun densityAndZoomChangeGridNotScrollPosition() {
        val one = TimelineFilmstrip.visible(20.0, 1200.0, 0.0, 320.0, 320.0, 1.0)
        val two = TimelineFilmstrip.visible(20.0, 2400.0, 0.0, 640.0, 640.0, 2.0)
        assertEquals(one.map { it.fraction }, two.map { it.fraction })
        val zoomed = cells(0.0, full = 2400.0)
        assertTrue(zoomed.first().fraction < one.first().fraction)
        assertEquals(150.0, TimelineFilmstrip.spacing(3600.0, 0L), 0.0)
    }
}
