package com.jongseowon.frameeditor.media

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Movie
import android.graphics.Canvas
import java.io.File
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
import com.jongseowon.frameeditor.model.TextDesign
import com.jongseowon.frameeditor.model.SubtitleLineLayout
import com.jongseowon.frameeditor.model.TextPreviewCorner
import com.jongseowon.frameeditor.model.animationPose
import com.jongseowon.frameeditor.model.poseAt
import kotlin.math.ceil
import kotlin.math.min

// 출력/미리보기 동일 좌표·글꼴·줄바꿈·서식·키프레임. 화면 DPI가 아닌 영상의 짧은 변을 기준으로 합니다.
class TextArtworkRenderer(private val asset: (String) -> File? = { null }) {
    private data class Sticker(val bitmap: Bitmap?, val movie: Movie?, val width: Int, val height: Int)
    private val stickers = object : android.util.LruCache<String, Sticker>(16 * 1024 * 1024) {
        override fun sizeOf(key: String, value: Sticker): Int = value.bitmap?.allocationByteCount ?: (value.width.toLong() * value.height * 4).coerceIn(1L, 16L * 1024 * 1024).toInt()
    }
    private fun sticker(name: String): Sticker? {
        stickers.get(name)?.let { return it }
        val file = asset(name)?.takeIf { it.isFile } ?: return null
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, options)
        if (options.outWidth <= 0 || options.outHeight <= 0) return null
        val movie = if (options.outMimeType == "image/gif" && maxOf(options.outWidth, options.outHeight) <= 1024) Movie.decodeFile(file.absolutePath) else null
        val result = if (movie != null) Sticker(null, movie, movie.width(), movie.height()) else {
            val sample = generateSequence(1) { it * 2 }.first { maxOf(options.outWidth, options.outHeight) / it <= 1024 }
            val bitmap = BitmapFactory.decodeFile(file.absolutePath, BitmapFactory.Options().apply { inSampleSize = sample }) ?: return null
            Sticker(bitmap, null, bitmap.width, bitmap.height)
        }
        stickers.put(name, result); return result
    }
    private data class Key(val text: String, val font: String, val style: String, val alignment: String,
                           val color: Long, val fontSize: Float, val width: Int, val height: Int, val fitExplicitLines: Boolean, val design: TextDesign)
    private data class Artwork(val layout: StaticLayout, val paddingX: Float, val paddingY: Float)
    private val cache = object : LinkedHashMap<Key, Artwork>(16, .75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Key, Artwork>?) = size > 32
    }
    private val customFonts=android.util.LruCache<String,Typeface>(8)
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
        val key = Key(item.text, item.font, item.style, item.alignment, item.color, item.fontSize, width, height, item.fitExplicitLines, item.design)
        return cache.getOrPut(key) {
            val unit = min(width, height).coerceAtLeast(1) / 360f
            val horizontal = 9f * unit
            val vertical = 6f * unit
            val textPaint = TextPaint(Paint.ANTI_ALIAS_FLAG).apply {
                textSize = item.fontSize.coerceIn(8f, 96f) * unit
                color = item.color.toInt()
                letterSpacing = item.design.letterSpacing.coerceIn(-.1f,.5f)
                val family = when (item.font) { "serif" -> "serif"; "mono" -> "monospace"; else -> "sans-serif" }
                val bold = item.design.bold ?: (item.style != "cinema")
                val style=(if(bold)Typeface.BOLD else Typeface.NORMAL) or (if(item.design.italic)Typeface.ITALIC else Typeface.NORMAL)
                val custom=item.font.removePrefix("asset:").takeIf{item.font.startsWith("asset:")&&it.matches(Regex("font_[A-Za-z0-9_-]+[.]font"))}
                val loaded=custom?.let{name->customFonts.get(name)?:asset(name)?.takeIf{it.isFile&&it.length()<=16L*1024*1024}?.let{file->runCatching{Typeface.createFromFile(file)}.getOrNull()?.also{customFonts.put(name,it)}}}
                typeface=if(loaded!=null)Typeface.create(loaded,style)else Typeface.create(family,style)
            }
            val text = (if(item.fitExplicitLines) SubtitleLineLayout.lines(item.text).joinToString("\n") else item.text).ifEmpty { " " }
            val maxWidth = (width * .96f - horizontal * 2).toInt().coerceAtLeast(1)
            if(item.fitExplicitLines) {
                val preferred = textPaint.textSize
                val budget = (maxWidth - 2).coerceAtLeast(1).toFloat()
                if(Layout.getDesiredWidth(text,textPaint)>budget) {
                    var low = min(.01f, preferred)
                    var high = preferred
                    repeat(18) {
                        textPaint.textSize = (low+high)/2
                        if(Layout.getDesiredWidth(text,textPaint)<=budget) low=textPaint.textSize else high=textPaint.textSize
                    }
                    textPaint.textSize = low
                }
            }
            val natural = ceil(Layout.getDesiredWidth(text, textPaint)).toInt().coerceAtLeast(1)
            val textWidth = min(maxWidth, natural + if(item.fitExplicitLines) 1 else 0)
            val alignment = when (item.alignment) {
                "left" -> Layout.Alignment.ALIGN_NORMAL
                "right" -> Layout.Alignment.ALIGN_OPPOSITE
                else -> Layout.Alignment.ALIGN_CENTER
            }
            Artwork(StaticLayout.Builder.obtain(text, 0, text.length, textPaint, textWidth)
                .setAlignment(alignment).setIncludePad(true).setLineSpacing(item.design.lineSpacing * unit, 1f).build(), horizontal, vertical)
        }
    }

    internal fun renderedLineCount(item:TextOverlay,width:Int,height:Int):Int = artwork(item,width,height).layout.lineCount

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
            val drawing = item.drawing
            val image = item.imageFile?.let(::sticker)
            // Images and vector drawings do not need StaticLayout or font resolution.
            val art = if (drawing == null && image == null) artwork(item, width, height) else null
            val pose = item.poseAt(time)
            val effect = item.animationPose(time, suppressAnimation)
            val x = (pose.x + effect.x) * width
            val y = (pose.y + effect.y) * height
            val scale = pose.scale * effect.scale
            val alpha = (pose.opacity * effect.alpha).coerceIn(0f, 1f)
            val imageUnit = if (image != null) min(width, height) * .2f / maxOf(image.width, image.height).coerceAtLeast(1) else 0f
            val bounds = if (drawing != null) DrawingArtworkRenderer.bounds(drawing,width,height) else {
                val halfWidth = if (image != null) image.width * imageUnit / 2 else requireNotNull(art).let { it.layout.width / 2f + it.paddingX }
                val halfHeight = if (image != null) image.height * imageUnit / 2 else requireNotNull(art).let {
                    it.layout.height / 2f + it.paddingY + kotlin.math.abs(item.design.curve)*min(width,height)/360f
                }
                RectF(-halfWidth, -halfHeight, halfWidth, halfHeight)
            }
            val saved = canvas.save()
            canvas.translate(x, y); canvas.rotate(pose.rotation); canvas.scale(scale, scale)
            val background = item.design.background?.toInt() ?: when (item.style) {
                "paper" -> Color.WHITE
                "violet" -> 0xFF5731BA.toInt()
                "clean", "cinema" -> Color.TRANSPARENT
                else -> 0xA6000000.toInt()
            }
            if (drawing != null) {
                val origin=canvas.save();canvas.translate(-width/2f,-height/2f)
                DrawingArtworkRenderer.draw(canvas,drawing,width,height,alpha);canvas.restoreToCount(origin)
            } else if (image == null) {
            checkNotNull(art)
            paint.style = Paint.Style.FILL
            paint.shader = null
            paint.color = background
            val backgroundDesign=item.design
            val radius=art.paddingY*1.33f
            backgroundDesign.backgroundGradientEnd?.let { end ->
                val angle=Math.toRadians(backgroundDesign.backgroundGradientAngle.toDouble())
                val dx=kotlin.math.cos(angle).toFloat();val dy=kotlin.math.sin(angle).toFloat()
                val distance=kotlin.math.abs(dx)*bounds.width()/2+kotlin.math.abs(dy)*bounds.height()/2
                if(distance>.001f){
                    val cx=bounds.centerX();val cy=bounds.centerY()
                    paint.shader=android.graphics.LinearGradient(cx-dx*distance,cy-dy*distance,cx+dx*distance,cy+dy*distance,background,end.toInt(),android.graphics.Shader.TileMode.CLAMP)
                }
            }
            paint.alpha=if(paint.shader==null)(Color.alpha(background)*alpha).toInt()else (255*alpha).toInt()
            canvas.drawRoundRect(bounds,radius,radius,paint)
            paint.shader=null
            val border=(backgroundDesign.backgroundBorderWidth*min(width,height)/360f).coerceAtMost(min(bounds.width(),bounds.height())/2)
            if(border>0f){
                val inner=RectF(bounds).apply{inset(border/2,border/2)}
                paint.style=Paint.Style.STROKE;paint.strokeWidth=border
                paint.color=backgroundDesign.backgroundBorderColor.toInt()
                paint.alpha=(Color.alpha(paint.color)*alpha).toInt()
                val r=(radius-border/2).coerceAtLeast(0f)
                canvas.drawRoundRect(inner,r,r,paint)
                paint.style=Paint.Style.FILL
            }
            val textOrigin = canvas.save()
            canvas.translate(-art.layout.width / 2f, -art.layout.height / 2f)
            val unit = min(width, height).coerceAtLeast(1) / 360f
            val textPaint = art.layout.paint
            val design = item.design
            textPaint.shader=null
            fun drawStyledText(){
                if(kotlin.math.abs(design.curve)<.001f)art.layout.draw(canvas) else {
                    for(line in 0 until art.layout.lineCount){
                        val text=art.layout.text.subSequence(art.layout.getLineStart(line),art.layout.getLineEnd(line)).toString().trimEnd('\n','\r')
                        val baseline=art.layout.getLineBaseline(line).toFloat();val left=art.layout.getLineLeft(line)
                        val span=art.layout.getLineWidth(line).coerceAtLeast(1f)
                        val path=android.graphics.Path().apply{moveTo(left,baseline);quadTo(left+span/2,baseline+design.curve*unit*2,left+span+unit,baseline)}
                        canvas.drawTextOnPath(text,path,0f,0f,textPaint)
                    }
                }
            }
            textPaint.clearShadowLayer()
            if (design.shadowRadius > 0f) {
                val shadow = design.shadowColor.toInt()
                textPaint.setShadowLayer(design.shadowRadius * unit, design.shadowDistance * unit,
                    design.shadowDistance * unit, (shadow and 0x00FFFFFF) or ((Color.alpha(shadow) * alpha).toInt() shl 24))
            }
            if (design.outlineWidth > 0f) {
                textPaint.style = Paint.Style.STROKE
                textPaint.strokeJoin = Paint.Join.ROUND
                textPaint.strokeWidth = design.outlineWidth * unit
                textPaint.color = design.outlineColor.toInt()
                textPaint.alpha = (Color.alpha(design.outlineColor.toInt()) * alpha).toInt()
                drawStyledText()
                textPaint.clearShadowLayer()
            }
            textPaint.style = Paint.Style.FILL
            textPaint.color = item.color.toInt()
            textPaint.alpha = (Color.alpha(item.color.toInt()) * alpha).toInt()
            design.gradientEnd?.let{end->
                val rad=Math.toRadians(design.gradientAngle.toDouble());val dx=kotlin.math.cos(rad).toFloat();val dy=kotlin.math.sin(rad).toFloat()
                val cx=art.layout.width/2f;val cy=art.layout.height/2f;val radius=kotlin.math.abs(dx)*cx+kotlin.math.abs(dy)*cy
                if(radius>.001f)textPaint.shader=android.graphics.LinearGradient(cx-dx*radius,cy-dy*radius,cx+dx*radius,cy+dy*radius,item.color.toInt(),end.toInt(),android.graphics.Shader.TileMode.CLAMP)
            }
            drawStyledText()
            textPaint.shader=null
            textPaint.clearShadowLayer()
            canvas.restoreToCount(textOrigin)
            } else {
                paint.reset(); paint.isAntiAlias = true; paint.isFilterBitmap = true; paint.alpha = (alpha * 255).toInt()
                image.bitmap?.let { canvas.drawBitmap(it, null, bounds, paint) }
                image.movie?.let { movie ->
                    val save = canvas.save()
                    canvas.translate(bounds.left, bounds.top); canvas.scale(imageUnit, imageUnit)
                    movie.setTime((((time - item.start).coerceAtLeast(0.0) * 1000).toLong() % movie.duration().coerceAtLeast(1)).toInt())
                    movie.draw(canvas, 0f, 0f, paint); canvas.restoreToCount(save)
                }
            }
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
class ProjectTextOverlay(private val overlays: List<TextOverlay>, asset: (String) -> File? = { null }) : CanvasOverlay(true) {
    private val renderer = TextArtworkRenderer(asset)
    private val frameIndex = OverlayFrameIndex(overlays)
    override fun onDraw(canvas: Canvas, presentationTimeUs: Long) {
        canvas.drawColor(Color.TRANSPARENT, android.graphics.PorterDuff.Mode.CLEAR)
        val time = presentationTimeUs / 1_000_000.0
        renderer.draw(canvas, canvas.width, canvas.height, frameIndex.at(time), time)
    }
}
