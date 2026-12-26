package com.jongseowon.frameeditor.media

import kotlin.math.abs
import kotlin.math.max

/** The selected FPS is a ceiling, not a promise of constant frame cadence. */
internal object ExportOutputValidation {
    fun hasSpace(durationSeconds: Double, bitrateMbps: Int, freeBytes: Long, reserveBytes: Long): Boolean {
        if (!durationSeconds.isFinite() || durationSeconds <= 0 || bitrateMbps !in 1..200 ||
            reserveBytes < 0 || freeBytes < reserveBytes) return false
        val bytes = durationSeconds * (bitrateMbps * 1_000_000L + 256_000L) / 8.0
        return bytes.isFinite() && bytes <= (freeBytes - reserveBytes).toDouble()
    }

    fun matches(expectedSeconds: Double, actualMs: Long?, frames: Int, fpsLimit: Int): Boolean {
        if (!expectedSeconds.isFinite() || expectedSeconds <= 0 || actualMs == null || actualMs <= 0 || frames <= 0 || fpsLimit < 0) return false
        val expectedMs = expectedSeconds * 1000.0
        if (!expectedMs.isFinite()) return false
        val seconds = actualMs / 1000.0
        val fps = frames / seconds
        // Permit frame quantization and modest timestamp drift without accepting
        // severely truncated short clips or many seconds of loss on long projects.
        val frameTolerance = (2000.0 / fps).coerceIn(100.0, 500.0)
        val longTolerance = (expectedMs * .001).coerceAtMost(2000.0)
        val tolerance = max(frameTolerance, longTolerance).coerceAtMost(expectedMs * .25 + 50.0)
        return abs(actualMs - expectedMs) <= tolerance &&
            (fpsLimit == 0 || fps <= fpsLimit + max(.5, 2.0 / seconds))
    }
}
