package com.jongseowon.frameeditor.model

import kotlin.math.max
import kotlin.math.min

/**
 * LAYOUT-001 / MOTION-003.
 * Apple 합성기와 같은 좌상단 정규화 좌표, 소스 시간(초) 및 구간 경계 규약입니다.
 * 이 순수 모델은 향후 Android 미리보기와 실제 합성기가 공통으로 사용합니다.
 * 현재 MediaRenderer는 단일 영상 시퀀스만 지원하며 미작동 편집 UI를 노출하지 않습니다.
 */
data class LayoutCell(
    val x: Double, val y: Double, val width: Double, val height: Double, val fill: Boolean,
) {
    init {
        require(listOf(x, y, width, height).all { it.isFinite() })
        require(x in 0.0..1.0 && y in 0.0..1.0 && width in 0.02..1.0 && height in 0.02..1.0)
    }

    data class Crop(val x: Double, val y: Double, val width: Double, val height: Double)
    data class Size(val width: Double, val height: Double)

    /** iOS ClipCrop.full.fitted와 같은 중앙 크롭. 방향 보정 이후 크기를 입력합니다. */
    fun crop(canvas: Size, source: Size): Crop? {
        if (!fill || !valid(canvas) || !valid(source)) return null
        val ratio = canvas.width * width / (canvas.height * height) * source.height / source.width
        val w = min(1.0, ratio).coerceAtLeast(0.02)
        val h = min(1.0, 1.0 / ratio).coerceAtLeast(0.02)
        return Crop((1.0 - w) / 2, (1.0 - h) / 2, w, h)
    }

    fun fittedSize(canvas: Size, source: Size, scale: Double = 1.0): Size? {
        if (!valid(canvas) || !valid(source) || !scale.isFinite()) return null
        val crop = crop(canvas, source)
        val w = source.width * (crop?.width ?: 1.0)
        val h = source.height * (crop?.height ?: 1.0)
        val factor = min(canvas.width * width / w, canvas.height * height / h) * scale.coerceIn(0.4, 3.0)
        return Size(w * factor, h * factor)
    }

    private fun valid(size: Size) = size.width.isFinite() && size.height.isFinite() &&
        size.width > 0 && size.height > 0
}

enum class VideoLayoutPreset(val stableId: String, val cells: List<LayoutCell>) {
    FREE("free", emptyList()),
    TOP_LEFT("topLeft", listOf(LayoutCell(0.185, 0.17, 0.29, 0.26, false))),
    TOP_RIGHT("topRight", listOf(LayoutCell(0.815, 0.17, 0.29, 0.26, false))),
    BOTTOM_LEFT("bottomLeft", listOf(LayoutCell(0.185, 0.83, 0.29, 0.26, false))),
    BOTTOM_RIGHT("bottomRight", listOf(LayoutCell(0.815, 0.83, 0.29, 0.26, false))),
    SIDE_BY_SIDE("sideBySide", listOf(LayoutCell(0.25, 0.5, 0.5, 1.0, true), LayoutCell(0.75, 0.5, 0.5, 1.0, true))),
    STACKED("stacked", listOf(LayoutCell(0.5, 0.25, 1.0, 0.5, true), LayoutCell(0.5, 0.75, 1.0, 0.5, true))),
    GRID("grid", listOf(
        LayoutCell(0.25, 0.25, 0.5, 0.5, true),
        LayoutCell(0.75, 0.25, 0.5, 0.5, true),
        LayoutCell(0.25, 0.75, 0.5, 0.5, true),
        LayoutCell(0.75, 0.75, 0.5, 0.5, true),
    ));

    val requiredMediaCount: Int? get() = cells.size.takeIf { this != FREE }

    data class LayerPlan(val clip: EditClip, val start: Double, val cell: LayoutCell?, val muted: Boolean = true)

    fun plan(clips: List<EditClip>, start: Double, projectDuration: Double): List<LayerPlan>? {
        if (clips.isEmpty() || !start.isFinite() || !projectDuration.isFinite() || start < 0 ||
            projectDuration - start <= 0.02 || clips.any { !it.duration.isFinite() || it.duration <= 0.02 }) return null
        if (requiredMediaCount?.let { clips.size != it } == true) return null
        val common = min(projectDuration - start, clips.minOf { it.duration })
        return clips.mapIndexed { index, clip ->
            val placed = if (this == FREE) clip else clip.copy(end = min(clip.end, clip.start + common * clip.speed.coerceIn(0.25, 2.0)))
            LayerPlan(placed, start, cells.getOrNull(index))
        }
    }
}

data class MotionPose(val x: Double = 0.5, val y: Double = 0.5, val scale: Double = 1.0) {
    init {
        require(x.isFinite() && y.isFinite() && scale.isFinite())
        require(x in -1.0..2.0 && y in -1.0..2.0 && scale in 0.25..4.0)
    }
}

enum class MotionPreset(val first: MotionPose, val last: MotionPose) {
    ZOOM_IN(MotionPose(), MotionPose(scale = 1.8)),
    ZOOM_OUT(MotionPose(scale = 1.8), MotionPose()),
    PAN_LEFT(MotionPose(x = 0.75, scale = 1.5), MotionPose(x = 0.25, scale = 1.5)),
    PAN_RIGHT(MotionPose(x = 0.25, scale = 1.5), MotionPose(x = 0.75, scale = 1.5)),
}

data class PanZoomSettings(
    val startFraction: Double = 0.0,
    val endFraction: Double = 1.0,
    val first: MotionPose = MotionPreset.ZOOM_IN.first,
    val last: MotionPose = MotionPreset.ZOOM_IN.last,
) {
    init {
        require(startFraction.isFinite() && endFraction.isFinite() &&
            startFraction >= 0 && endFraction <= 1 && endFraction > startFraction)
    }

    fun withFraction(value: Double, end: Boolean, duration: Double): PanZoomSettings {
        if (!value.isFinite() || !duration.isFinite() || duration <= 0.02) return this
        val gap = min(0.5, max(0.001, (1.0 / 30.0) / duration))
        return if (end) copy(endFraction = min(1.0, max(startFraction + gap, value)))
        else copy(startFraction = max(0.0, min(endFraction - gap, value)))
    }

    fun sourceRange(clip: EditClip): ClosedFloatingPointRange<Double> {
        require(clip.end > clip.start && clip.end.isFinite() && clip.start.isFinite())
        val length = clip.end - clip.start
        return clip.start + startFraction * length..clip.start + endFraction * length
    }

    /** Swift MotionInterpolation easeInOut(t) = t²(3−2t). A/B 구간 밖은 고정합니다. */
    fun poseAtSourceTime(time: Double, clip: EditClip): MotionPose {
        val range = sourceRange(clip)
        val t = if (time.isFinite()) ((time - range.start) / (range.endInclusive - range.start)).coerceIn(0.0, 1.0) else 0.0
        val eased = t * t * (3 - 2 * t)
        fun lerp(a: Double, b: Double) = a + (b - a) * eased
        return MotionPose(lerp(first.x, last.x), lerp(first.y, last.y), lerp(first.scale, last.scale))
    }
}
