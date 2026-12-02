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

    fun hit(x: Float, y: Float): TextOverlay? = hitRects.asReversed().firstOrNull { it.second.contains(x, y) }?.first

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
             editingId: String? = null, suppressAnimation: Boolean = false, preview: Boolean = false) {
        if (width <= 0 || height <= 0) return
        val hits = if (preview) mutableListOf<Pair<TextOverlay, RectF>>() else null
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
            if (item.id == editingId) {
                paint.style = Paint.Style.STROKE; paint.color = 0xFFB5F36B.toInt()
                paint.strokeWidth = maxOf(1f, min(width, height) / 360f)
                canvas.drawRoundRect(bounds, art.paddingY * 1.33f, art.paddingY * 1.33f, paint)
            }
            if (hits != null) {
                val mapped = RectF(bounds)
                val transform = Matrix().apply {
                    setScale(scale, scale); postRotate(pose.rotation); postTranslate(x, y)
                }
                transform.mapRect(mapped)
                hits.add(item to mapped)
            }
            canvas.restoreToCount(saved)
        }
        canvas.restoreToCount(view)
        if (hits != null) hitRects = hits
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
