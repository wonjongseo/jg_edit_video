package com.jongseowon.frameeditor.model

import java.util.UUID
import kotlin.math.abs

/** 클립 키는 원본 초 단위로 보관하여 트림·분할·배속 변경에도 불필요한 키가 생성되지 않습니다. */
data class ClipPose(val x: Float = 0f, val y: Float = 0f, val scale: Float = 1f, val rotation: Float = 0f,
                    val anchorX: Float = .5f, val anchorY: Float = .5f)
data class ClipMotionKey(val sourceTime: Double, val pose: ClipPose = ClipPose(), val easing: String = "linear")
data class ClipAppearance(
    val pose: ClipPose = ClipPose(),
    val keys: List<ClipMotionKey> = emptyList(),
    val panZoomStart: Double? = null,
    val panZoomEnd: Double? = null,
    val filter: String = "none",
    val brightness: Float = 0f,
    val contrast: Float = 0f,
    val blur: Float = 0f,
    val mosaic: Float = 0f,
    val mirror: Boolean = false,
    val mask: String = "none",
    val animationIn: String = "none",
    val animationOut: String = "none",
    val animationSeconds: Double = 0.5,
    val transition: String = "none",
    val transitionSeconds: Double = 0.5,
    val volume: Float = 1f,
    val fadeIn: Double = 0.0,
    val fadeOut: Double = 0.0,
    val animationLoop: String = "none",
) {
    fun poseAt(source: Double): ClipPose {
        val sorted = keys.sortedBy { it.sourceTime }
        val left = sorted.lastOrNull { it.sourceTime <= source } ?: return sorted.firstOrNull()?.pose ?: pose
        val right = sorted.firstOrNull { it.sourceTime > source } ?: return left.pose
        val f = ClipMotionCurves.progress(left.easing, (source-left.sourceTime)/(right.sourceTime-left.sourceTime)).toFloat()
        fun lerp(a: Float, b: Float) = a + (b - a) * f
        return ClipPose(lerp(left.pose.x, right.pose.x), lerp(left.pose.y, right.pose.y),
            lerp(left.pose.scale, right.pose.scale), lerp(left.pose.rotation, right.pose.rotation),
            lerp(left.pose.anchorX, right.pose.anchorX).coerceIn(0f,1f), lerp(left.pose.anchorY,right.pose.anchorY).coerceIn(0f,1f))
    }
    fun withKey(source: Double, value: ClipPose): ClipAppearance =
        copy(keys = (keys.filter { abs(it.sourceTime - source) > 0.001 } +
            ClipMotionKey(source,value,keys.firstOrNull { abs(it.sourceTime-source) <= .001 }?.easing ?: "linear")).sortedBy { it.sourceTime })
    fun curveAtKey(source: Double): String? {
        val index = keys.indexOfFirst { abs(it.sourceTime-source) <= .001 }
        return if (index >= 0 && index < keys.lastIndex) keys[index].easing else null
    }
    fun withCurve(source: Double, easing: String): ClipAppearance {
        if (curveAtKey(source) == null) return this
        return copy(keys = keys.map { if (abs(it.sourceTime-source) <= .001) it.copy(easing=easing) else it })
    }
    fun panZoom(from: Double, to: Double, first: ClipPose, last: ClipPose): ClipAppearance {
        require(from.isFinite() && to.isFinite() && from < to)
        val retained = keys.filterNot { key ->
            listOfNotNull(panZoomStart, panZoomEnd, from, to).any { abs(key.sourceTime - it) < .001 }
        }
        return copy(keys = (retained + listOf(ClipMotionKey(from, first), ClipMotionKey(to, last))).sortedBy { it.sourceTime },
            panZoomStart = from, panZoomEnd = to)
    }
}

/** 저장된 선택 영상의 값으로 기존 도구의 적용 표시를 계산합니다. */
fun EditClip.isToolApplied(tool: String): Boolean {
    val a = appearance
    return when (tool) {
        "속도" -> abs(speed - 1.0) > .000001
        "효과" -> a.filter != "none" || a.brightness != 0f || a.contrast != 0f ||
            a.blur != 0f || a.mosaic != 0f || a.mirror || a.pose.rotation != 0f ||
            a.volume != 1f
        "애니메이션" -> listOf(a.animationIn, a.animationOut, a.animationLoop).any { it != "none" }
        "화면전환" -> a.transition != "none"
        "마스크" -> a.mask != "none"
        "Pan & Zoom" -> a.panZoomStart != null && a.panZoomEnd != null
        "키프레임" -> a.keys.isNotEmpty()
        else -> false
    }
}

data class AudioLayer(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val fileName: String,
    val name: String,
    val sourceDuration: Double,
    val sourceStart: Double = 0.0,
    val sourceEnd: Double = sourceDuration,
    val start: Double = 0.0,
    val volume: Float = 1f,
    val fadeIn: Double = 0.0,
    val fadeOut: Double = 0.0,
) {
    val duration: Double get() = (sourceEnd - sourceStart).coerceAtLeast(0.0)
    val end: Double get() = start + duration
    fun split(time: Double): Pair<AudioLayer, AudioLayer>? {
        if (time <= start + 0.05 || time >= end - 0.05) return null
        val source = sourceStart + time - start
        // 분할 경계에 새 페이드를 만들지 않고 양 끝의 기존 페이드만 유지합니다.
        return copy(sourceEnd = source, fadeOut = 0.0) to copy(id = UUID.randomUUID().toString().uppercase(),
            sourceStart = source, start = time, fadeIn = 0.0)
    }
    fun moveBy(delta: Double, projectDuration: Double) = copy(start = (start + delta).coerceIn(0.0, (projectDuration - duration).coerceAtLeast(0.0)))
}

data class VideoLayer(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val clip: EditClip,
    val start: Double,
    val x: Float = 0.65f,
    val y: Float = 0.65f,
    val scale: Float = 0.35f,
    val opacity: Float = 1f,
    val layout: LayoutCell? = null,
) { val end: Double get() = start + clip.duration }

data class ExportOptions(val height: Int = 1080, val fpsLimit: Int = 0, val bitrateMbps: Int = 12)

enum class SnapStrength(val radiusDp: Float) { OFF(0f), WEAK(5f), NORMAL(10f), STRONG(18f) }

/** 화면 dp 기반 스냅 허용 범위를 사용하고 빠른 이동은 스냅하지 않습니다. */
fun snapTimelineTime(raw: Double, anchors: List<Double>, secondsPerPixel: Double, density: Float,
                     speedPixelsPerSecond: Float, strength: SnapStrength): Double {
    if (!raw.isFinite() || secondsPerPixel <= 0 || strength == SnapStrength.OFF ||
        abs(speedPixelsPerSecond) > 450f * density) return raw
    val tolerance = secondsPerPixel * strength.radiusDp * density
    return anchors.filter { it.isFinite() }.minByOrNull { abs(it - raw) }?.takeIf { abs(it - raw) <= tolerance } ?: raw
}

/** 선택 오디오 직후 복제하고 충돌한 후속 오디오만 이동합니다. */
fun EditProject.duplicateAudio(id: String): EditProject {
    val item = audio.firstOrNull { it.id == id } ?: return this
    if (item.end + item.duration > duration + 0.001) return this
    val duplicate = item.copy(id = UUID.randomUUID().toString().uppercase(), start = item.end)
    var occupiedUntil = duplicate.end
    val shifted = audio.sortedBy { it.start }.map { layer ->
        if (layer.id != id && layer.start >= item.end - .001 && layer.start < occupiedUntil) {
            layer.copy(start = occupiedUntil).also { occupiedUntil = it.end }
        } else layer
    }
    if (shifted.any { it.end > duration + .001 }) return this
    return copy(audio = (shifted + duplicate).sortedBy { it.start })
}

fun EditProject.timelineAnchors(): List<Double> = buildList {
    add(0.0); var t = 0.0
    for (clip in clips) {
        for (key in clip.appearance.keys) if (key.sourceTime in clip.start..clip.end)
            add(t + (key.sourceTime - clip.start) / clip.speed)
        t += clip.duration; add(t)
    }
    overlays.forEach { layer -> add(layer.start); add(layer.end); addAll(layer.keyframes.map { it.time }) }
    audio.forEach { add(it.start); add(it.end) }
    videoLayers.forEach { add(it.start); add(it.end) }
}.distinct().sorted()
