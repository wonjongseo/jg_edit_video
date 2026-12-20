package com.jongseowon.frameeditor.model

import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import java.util.UUID

// Source-time ranges survive split, trim and speed changes without moving the effect.
data class AndroidClipEffect(
    val id: String = UUID.randomUUID().toString(),
    val kind: String,
    val sourceStart: Double,
    val sourceEnd: Double,
    val intensity: Float = 1f,
    val camcorder: AndroidCamcorderSettings? = null
) {
    val amount get() = intensity.takeIf { it.isFinite() }?.coerceIn(0f, 1f) ?: 0f
    fun activeAt(sourceTime: Double) = sourceTime.isFinite() && sourceTime >= sourceStart && sourceTime < sourceEnd && amount > 0f
    fun effectTime(sourceTime: Double, speed: Double) = ((sourceTime - sourceStart) / speed.coerceIn(.25, 10.0)).coerceAtLeast(0.0)
}

data class AndroidCamcorderSettings(
    val showREC: Boolean = true, val showDate: Boolean = true, val showTime: Boolean = true,
    val showFrame: Boolean = true, val noise: Float = .65f,
    val timestampMillis: Long = System.currentTimeMillis(), val zoneId: String = ZoneId.systemDefault().id
) {
    val noiseAmount get() = noise.takeIf { it.isFinite() }?.coerceIn(0f, 1f) ?: .65f
    val zone: ZoneId get() = runCatching { ZoneId.of(zoneId) }.getOrDefault(ZoneId.of("UTC"))
    fun stampLines(): List<String> {
        val date = Instant.ofEpochMilli(timestampMillis).atZone(zone)
        return buildList {
            if (showTime) add(DateTimeFormatter.ofPattern("a hh:mm", Locale.US).format(date))
            if (showDate) add(DateTimeFormatter.ofPattern("MMM. dd yyyy", Locale.US).format(date).uppercase(Locale.US))
        }
    }
    companion object {
        val sample = AndroidCamcorderSettings(timestampMillis = 946728000000L, zoneId = "UTC")
    }
}

object AndroidVideoEffects {
    // Only list effects implemented by the shared Media3 renderer.
    val ids = listOf("camcorder_vhs", "vhs", "retro", "rgb_split", "rgb_wave", "scanlines", "glitch", "signal_shift", "viewfinder")
    fun toggle(stack: List<AndroidClipEffect>, kind: String, start: Double, end: Double): List<AndroidClipEffect> {
        if (kind !in ids || !start.isFinite() || !end.isFinite() || end <= start) return stack
        if (stack.any { it.kind == kind }) return stack.filterNot { it.kind == kind }
        return stack + AndroidClipEffect(kind = kind, sourceStart = start, sourceEnd = end,
            camcorder = if (kind == "camcorder_vhs") AndroidCamcorderSettings() else null)
    }
}
