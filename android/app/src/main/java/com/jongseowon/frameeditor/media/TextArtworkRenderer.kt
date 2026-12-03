package com.jongseowon.frameeditor.media

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import android.text.Layout
import android.text.StaticLayout
import android.text.TextPaint
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.CanvasOverlay
import com.jongseowon.frameeditor.model.TextOverlay
import com.jongseowon.frameeditor.model.TextPreviewCorner
import com.jongseowon.frameeditor.model.animationPose
import com.jongseowon.frameeditor.model.poseAt
import kotlin.math.ceil
import kotlin.math.min

// 출력/미리보기 동일 좌표·글꼴·줄바꿈·서식·키프레임. 화면 DPI가 아닌 영상의 짧은 변을 기준으로 합니다.
class TextArtworkRenderer {
    private data class Key(val text: String, val font: String, val style: String, val alignment: String,
                           val color: Long, val fontSize: Float, val width: Int, val height: Int)
    private data class Artwork(val layout: StaticLayout, val paddingX: Float, val paddingY: Float)
    private val cache = object : LinkedHashMap<Key, Artwork>(16, .75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Key, Artwork>?) = size > 32
    }
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var hitRects: List<Pair<TextOverlay, RectF>> = emptyList()
    data class CornerHit(val item: TextOverlay, val corner: TextPreviewCorner, val time: Double, val halfTouchSize: Float)
    private var cornerHits: List<CornerHit> = emptyList()

    fun hit(x: Float, y: Float): TextOverlay? = hitRects.asReversed().firstOrNull { it.second.contains(x, y) }?.first
    fun hitCorner(x: Float, y: Float, maxTouchSize: Float): CornerHit? = cornerHits.filter {
        val radius = min(it.halfTouchSize, maxTouchSize / 2f)
        kotlin.math.abs(it.corner.x - x) <= radius && kotlin.math.abs(it.corner.y - y) <= radius
    }.minByOrNull {
        val dx = x - it.corner.x; val dy = y - it.corner.y
        dx * dx + dy * dy
    }

    private fun artwork(item: TextOverlay, width: Int, height: Int): Artwork {
        val key = Key(item.text, item.font, item.style, item.alignment, item.color, item.fontSize, width, height)
        return cache.getOrPut(key) {
            val unit = min(width, height).coerceAtLeast(1) / 360f
            val horizontal = 9f * unit
            val vertical = 6f * unit
            val textPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = item.fontSize.coerceIn(8f, 96f) * unit
                color = item.color.toInt()
                val family = when (item.font) { "serif" -> "serif"; "mono" -> "monospace"; else -> "sans-serif" }
                typeface = Typeface.create(family, if (item.style == "cinema") Typeface.NORMAL else Typeface.BOLD)
            }
            val text = item.text.ifEmpty { " " }
            val maxWidth = (width * .96f - horizontal * 2).toInt().coerceAtLeast(1)
            val natural = ceil(Layout.getDesiredWidth(text, textPaint)).toInt().coerceAtLeast(1)
            val textWidth = min(maxWidth, natural)
            val alignment = when (item.alignment) {
                "left" -> Layout.Alignment.ALIGN_NORMAL
                "right" -> Layout.Alignment.ALIGN_OPPOSITE
                else -> Layout.Alignment.ALIGN_CENTER
            }
            Artwork(StaticLayout.Builder.obtain(text, 0, text.length, textPaint, textWidth)
                .setAlignment(alignment).setIncludePad(true).build(), horizontal, vertical)
        }
    }

    fun draw(canvas: Canvas, width: Int, height: Int, items: List<TextOverlay>, time: Double,
             editingId: String? = null, suppressAnimation: Boolean = false, preview: Boolean = false,
             showSelection: Boolean = true, guideUnit: Float = 1f) {
        if (width <= 0 || height <= 0) return
        val hits = if (preview) mutableListOf<Pair<TextOverlay, RectF>>() else null
        val corners = if (preview) mutableListOf<CornerHit>() else null
        val view = canvas.save()
        canvas.clipRect(0f, 0f, width.toFloat(), height.toFloat())
        for (item in items) {
            if (item.id != editingId && (time < item.start || time >= item.end)) continue
            val art = artwork(item, width, height)
            val pose = item.poseAt(time)
            val effect = item.animationPose(time, suppressAnimation)
            val x = (pose.x + effect.x) * width
            val y = (pose.y + effect.y) * height
            val scale = pose.scale * effect.scale
            val alpha = (pose.opacity * effect.alpha).coerceIn(0f, 1f)
            val halfWidth = art.layout.width / 2f + art.paddingX
            val halfHeight = art.layout.height / 2f + art.paddingY
            val bounds = RectF(-halfWidth, -halfHeight, halfWidth, halfHeight)
            val saved = canvas.save()
            canvas.translate(x, y); canvas.rotate(pose.rotation); canvas.scale(scale, scale)
            val background = when (item.style) {
                "paper" -> Color.WHITE
                "violet" -> 0xFF5731BA.toInt()
                "clean", "cinema" -> Color.TRANSPARENT
                else -> 0xA6000000.toInt()
            }
            paint.style = Paint.Style.FILL
            paint.color = background
            paint.alpha = (Color.alpha(background) * alpha).toInt()
            canvas.drawRoundRect(bounds, art.paddingY * 1.33f, art.paddingY * 1.33f, paint)
            val textOrigin = canvas.save()
            canvas.translate(-art.layout.width / 2f, -art.layout.height / 2f)
            art.layout.paint.alpha = (Color.alpha(item.color.toInt()) * alpha).toInt()
            art.layout.draw(canvas)
            canvas.restoreToCount(textOrigin)
            val selected = preview && showSelection && item.id == editingId
            if (selected) drawSelectionCorners(canvas, bounds, scale, guideUnit)
            if (hits != null) {
                val mapped = RectF(bounds)
                val transform = Matrix().apply {
                    setScale(scale, scale); postRotate(pose.rotation); postTranslate(x, y)
                }
                transform.mapRect(mapped)
                hits.add(item to mapped)
                if (selected && corners != null) {
                    // 축 정렬 사각형 대신 실제 회전된 네 모서리만 히트 판정에 사용합니다.
                    val points = floatArrayOf(bounds.left, bounds.top, bounds.right, bounds.top,
                        bounds.left, bounds.bottom, bounds.right, bounds.bottom)
                    transform.mapPoints(points)
                    val radius = (min(bounds.width(), bounds.height()) * scale * 0.33f).coerceAtLeast(0.5f)
                    for (i in points.indices step 2) {
                        corners.add(CornerHit(item, TextPreviewCorner(points[i], points[i + 1], x, y), time, radius))
                    }
                }
            }
            canvas.restoreToCount(saved)
        }
        canvas.restoreToCount(view)
        if (hits != null) hitRects = hits
        if (corners != null) cornerHits = corners
    }

    private fun drawSelectionCorners(canvas: Canvas, bounds: RectF, scale: Float, guideUnit: Float) {
        val safeScale = scale.coerceAtLeast(0.01f)
        val length = min(10f * guideUnit / safeScale, min(bounds.width(), bounds.height()) * 0.22f)
        val path = android.graphics.Path().apply {
            for (sideX in listOf(-1f, 1f)) for (sideY in listOf(-1f, 1f)) {
                val x = if (sideX < 0f) bounds.left else bounds.right
                val y = if (sideY < 0f) bounds.top else bounds.bottom
                moveTo(x - sideX * length, y); lineTo(x, y); lineTo(x, y - sideY * length)
            }
        }
        paint.style = Paint.Style.STROKE
        paint.strokeJoin = Paint.Join.ROUND; paint.strokeCap = Paint.Cap.ROUND
        paint.color = 0xCC000000.toInt(); paint.strokeWidth = 3.5f * guideUnit / safeScale
        canvas.drawPath(path, paint)
        paint.color = 0xFFB5F36B.toInt(); paint.strokeWidth = 1.75f * guideUnit / safeScale
        canvas.drawPath(path, paint)
    }
}

@UnstableApi
class ProjectTextOverlay(private val overlays: List<TextOverlay>) : CanvasOverlay(true) {
    private val renderer = TextArtworkRenderer()
    override fun onDraw(canvas: Canvas, presentationTimeUs: Long) {
        canvas.drawColor(Color.TRANSPARENT, android.graphics.PorterDuff.Mode.CLEAR)
        renderer.draw(canvas, canvas.width, canvas.height, overlays, presentationTimeUs / 1_000_000.0)
    }
}
