package com.jongseowon.frameeditor.model

import java.util.UUID
import kotlin.math.abs

/** 클립 키는 원본 초 단위로 보관하여 트림·분할·배속 변경에도 불필요한 키가 생성되지 않습니다. */
data class ClipPose(val x: Float = 0f, val y: Float = 0f, val scale: Float = 1f, val rotation: Float = 0f,
                    val anchorX: Float = .5f, val anchorY: Float = .5f, val scaleX:Float=1f, val scaleY:Float=1f,val opacity:Float=1f)
enum class ClipMotionChannel {
    X,Y,SCALE,ROTATION,SCALE_X,SCALE_Y,ANCHOR_X,ANCHOR_Y,OPACITY;
    fun get(p:ClipPose):Float=when(this) {
        X->p.x; Y->p.y; SCALE->p.scale; ROTATION->p.rotation; ANCHOR_X->p.anchorX; ANCHOR_Y->p.anchorY; SCALE_X->p.scaleX; SCALE_Y->p.scaleY; OPACITY->p.opacity
    }
    fun set(p:ClipPose,v:Float):ClipPose=when(this) {
        X->p.copy(x=v); Y->p.copy(y=v); SCALE->p.copy(scale=v); ROTATION->p.copy(rotation=v); ANCHOR_X->p.copy(anchorX=v); ANCHOR_Y->p.copy(anchorY=v); SCALE_X->p.copy(scaleX=v); SCALE_Y->p.copy(scaleY=v); OPACITY->p.copy(opacity=v.coerceIn(0f,1f))
    }
}
data class ClipMotionKey(val sourceTime: Double, val pose: ClipPose = ClipPose(), val easing: String = "linear",
    val channels: Set<ClipMotionChannel> = ClipMotionChannel.entries.toSet(),
    val channelCurves: Map<ClipMotionChannel,String> = emptyMap())

/** Media3의 영상 내부 NDC 좌표를 캔버스 중심 대비 비율로 표시합니다. */
object ClipPositionCoordinates {
    fun fittedFactors(canvasAspect: Float, videoAspect: Float): Pair<Float,Float> {
        if (!canvasAspect.isFinite() || !videoAspect.isFinite() || canvasAspect <= 0 || videoAspect <= 0) return 1f to 1f
        return minOf(1f,videoAspect/canvasAspect) to minOf(1f,canvasAspect/videoAspect)
    }
    fun displayX(raw: Float, fitted: Float) = raw * fitted / 2
    fun displayY(raw: Float, fitted: Float) = -raw * fitted / 2
    fun storedX(display: Float, fitted: Float) = display * 2 / fitted
    fun storedY(display: Float, fitted: Float) = -display * 2 / fitted
}

data class OffscreenPipPlacement(val backgroundX: Float, val backgroundY: Float,
                                 val overlayX: Float, val overlayY: Float, val visible: Boolean)
fun pipPlacement(x: Float, y: Float, scale: Float): OffscreenPipPlacement {
    val targetX = x*2-1; val targetY = 1-y*2
    val bx = targetX.coerceIn(-1f,1f); val by = targetY.coerceIn(-1f,1f)
    val sx = (bx-targetX)/scale.coerceAtLeast(.001f)
    val sy = (by-targetY)/scale.coerceAtLeast(.001f)
    return OffscreenPipPlacement(bx,by,sx.coerceIn(-1f,1f),sy.coerceIn(-1f,1f),abs(sx) <= 1f && abs(sy) <= 1f)
}
data class ClipCrop(val left:Float=0f,val top:Float=0f,val right:Float=1f,val bottom:Float=1f) {
    fun normalized():ClipCrop {
        val l=left.takeIf{it.isFinite()}?.coerceIn(0f,.95f)?:0f
        val t=top.takeIf{it.isFinite()}?.coerceIn(0f,.95f)?:0f
        return ClipCrop(l,t,right.takeIf{it.isFinite()}?.coerceIn(l+.05f,1f)?:1f,bottom.takeIf{it.isFinite()}?.coerceIn(t+.05f,1f)?:1f)
    }
}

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
    val videoEffects: List<AndroidClipEffect> = emptyList(),
    val fillCanvas: Boolean = false,
    val mosaicRegions: List<MosaicRegion> = emptyList(),
    val originalGainKeys:List<AudioGainKey> = emptyList(),
    val crop:ClipCrop=ClipCrop(),
    val chroma:ChromaSettings?=null,
    val personCutout:PersonCutout?=null,
    val noiseThreshold:Float=0f,
    val pitchSemitones:Float=0f,
    val stabilization:StabilizationSettings?=null,
    val lutFile:String?=null,
    val lutIntensity:Float=1f,
    val backdrop:CanvasBackdrop?=null,
    val transitionTarget:String?=null,
    val transitionBefore:Double?=null,
    val transitionAfter:Double?=null,
) {
    fun poseAt(source: Double): ClipPose {
        return motionEvaluator().poseAt(source)
    }
    fun motionEvaluator() = ClipMotionEvaluator(pose, keys)
    fun withKey(source: Double, value: ClipPose): ClipAppearance =
        copy(keys = (keys.filter { abs(it.sourceTime - source) > 0.001 } +
            ClipMotionKey(source,value,keys.firstOrNull { abs(it.sourceTime-source) <= .001 }?.easing ?: "linear",
                channelCurves=keys.firstOrNull{abs(it.sourceTime-source)<=.001}?.channelCurves?:emptyMap())).sortedBy { it.sourceTime })
    fun channelKeys(channel:ClipMotionChannel)=keys.filter { channel in it.channels }.sortedBy{it.sourceTime}
    fun withChannel(source:Double,channel:ClipMotionChannel,value:Float):ClipAppearance {
        if(!source.isFinite() || !value.isFinite()) return this
        val old=keys.firstOrNull{abs(it.sourceTime-source)<=.001}
        val next=old?.copy(pose=channel.set(old.pose,value),channels=old.channels+channel)
            ?:ClipMotionKey(source,channel.set(poseAt(source),value),channels=setOf(channel))
        return copy(keys=(keys.filterNot{abs(it.sourceTime-source)<=.001}+next).sortedBy{it.sourceTime},
            panZoomStart=null,panZoomEnd=null)
    }
    fun removeChannel(source:Double,channel:ClipMotionChannel):ClipAppearance =
        copy(keys=keys.mapNotNull { k ->
            if(abs(k.sourceTime-source)>.001) k else {
                val remaining=k.channels-channel
                if(remaining.isEmpty()) null else k.copy(channels=remaining,channelCurves=k.channelCurves-channel)
            }
        },panZoomStart=null,panZoomEnd=null)
    fun channelCurve(source:Double,channel:ClipMotionChannel):String? {
        val list=channelKeys(channel)
        val i=list.indexOfFirst{abs(it.sourceTime-source)<=.001}
        return if(i>=0&&i<list.lastIndex) list[i].channelCurves[channel]?:list[i].easing else null
    }
    fun withChannelCurve(source:Double,channel:ClipMotionChannel,curve:String):ClipAppearance =
        if(channelCurve(source,channel)==null)this else copy(keys=keys.map{
            if(abs(it.sourceTime-source)<=.001)it.copy(channelCurves=it.channelCurves+(channel to curve))else it
        })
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

/** 합성 생성 시 한 번 정렬하고 프레임별 이진 검색으로 위치를 구합니다. */
class ClipMotionEvaluator(private val fallback: ClipPose, keys: List<ClipMotionKey>) {
    private val tracks=ClipMotionChannel.entries.associateWith { channel ->
        keys.filter{channel in it.channels}.sortedBy{it.sourceTime}.map{
            Triple(it.sourceTime,channel.get(it.pose),ClipMotionCurves.evaluator(it.channelCurves[channel]?:it.easing))
        }
    }
    fun poseAt(source:Double):ClipPose {
        var result=fallback
        for(channel in ClipMotionChannel.entries) {
            val points=tracks.getValue(channel)
            if(points.isEmpty())continue
            var low=0;var high=points.size
            while(low<high){val mid=(low+high) ushr 1;if(points[mid].first<=source)low=mid+1 else high=mid}
            val value=when {
                low==0->points.first().second
                low==points.size->points.last().second
                else->{val a=points[low-1];val b=points[low];a.second+(b.second-a.second)*a.third((source-a.first)/(b.first-a.first)).toFloat()}
            }
            result=channel.set(result,if(channel==ClipMotionChannel.ANCHOR_X||channel==ClipMotionChannel.ANCHOR_Y)value.coerceIn(0f,1f)else value)
        }
        return result
    }
}

/** 저장된 선택 영상의 값으로 기존 도구의 적용 표시를 계산합니다. */
fun EditClip.isToolApplied(tool: String): Boolean {
    val a = appearance
    return when (tool) {
        "속도" -> speedCurve != null || abs(speed - 1.0) > .000001
        "효과" -> a.videoEffects.any { it.amount > 0f && it.sourceStart < end && it.sourceEnd > start } || a.filter != "none" || a.brightness != 0f || a.contrast != 0f ||
            a.blur != 0f || a.mosaic != 0f || a.mosaicRegions.isNotEmpty() || a.mirror || a.pose.rotation != 0f
        "음량" -> a.volume != 1f || a.fadeIn != 0.0 || a.fadeOut != 0.0
        "애니메이션" -> listOf(a.animationIn, a.animationOut, a.animationLoop).any { it != "none" }
        "화면전환" -> a.transition != "none"
        "마스크" -> a.mask != "none"
        "자르기" -> a.crop!=ClipCrop()
        "불투명도" -> a.pose.opacity!=1f||a.keys.any{ClipMotionChannel.OPACITY in it.channels&&it.pose.opacity!=1f}
        "Pan & Zoom" -> a.panZoomStart != null && a.panZoomEnd != null
        "키프레임" -> a.keys.isNotEmpty()
        "역재생" -> derivedEditLabel == "역재생"
        else -> false
    }
}

/** 원본 비율 보존, 선택한 긴 변 및 프레임 속도 적용. 0은 원본. */
data class ReverseVideoSettings(val longEdge: Int = 0, val frameRate: Int = 0) {
    fun outputDimensions(width: Int, height: Int): Pair<Int,Int> {
        require(width > 0 && height > 0 && longEdge in listOf(0,854,1280,1920,2048,3840))
        val factor = if (longEdge == 0) 1.0 else longEdge.toDouble()/maxOf(width,height)
        fun even(value: Int) = ((value*factor/2).toInt()*2).coerceAtLeast(2)
        return even(width) to even(height)
    }
    fun outputFPS(source: Double): Double {
        require(frameRate in listOf(0,24,25,30,50,60))
        return (if (frameRate == 0) source else frameRate.toDouble()).also {
            require(it.isFinite() && it > 0 && it <= 240) { "원본 FPS를 확인하지 못했습니다. 프레임 속도를 선택해 주세요." }
        }
    }
    fun retrySuggestion(sourceLongEdge: Int, sourceFPS: Double): ReverseVideoSettings {
        val edge = if (longEdge == 0) sourceLongEdge else longEdge
        val smaller = listOf(854,1280,1920,2048,3840).lastOrNull { it < edge } ?: longEdge
        val fps = if (frameRate == 0) sourceFPS else frameRate.toDouble()
        val lowerRate = listOf(24,25,30,50,60).lastOrNull { it < fps-.5 }
            ?: if (frameRate == 0 && fps <= 0) 30 else frameRate
        return ReverseVideoSettings(smaller,lowerRate)
    }
}

// 파생 파일의 프레임 끝을 잘라서 원래 타임라인 길이 및 독립 레이어 위치를 유지합니다.
fun EditClip.reversed(fileName: String, mediaDuration: Double): EditClip {
    require(mediaDuration.isFinite() && mediaDuration > 0 && mediaDuration+.001 >= duration)
    fun mapped(value: Double) = (duration-timeMap.localAt(value)).coerceIn(0.0,duration)
    val times = (listOf(start,end) + appearance.keys.map { it.sourceTime }.filter { it in start..end }).distinct().sorted()
    val evaluator = appearance.motionEvaluator()
    val mappedKeys = if (appearance.keys.isEmpty()) emptyList() else
        times.map { ClipMotionKey(mapped(it),evaluator.poseAt(it),"easeInOut") }.sortedBy { it.sourceTime }
    val panA = appearance.panZoomStart?.let(::mapped)
    val panB = appearance.panZoomEnd?.let(::mapped)
    return copy(fileName=fileName,start=0.0,end=duration.coerceAtMost(mediaDuration),speed=1.0,speedCurve=null,
        sourceDuration=mediaDuration,derivedEditLabel="역재생", appearance=appearance.copy(
            mosaicRegions=appearance.mosaicRegions.mapNotNull { region ->
                val lo=maxOf(start,region.start); val hi=minOf(end,region.end)
                if(hi<=lo) null else {
                    val evaluator=region.evaluator()
                    val times=(listOf(lo,hi)+region.keys.map { it.time }.filter { it in lo..hi }).distinct()
                    region.copy(start=mapped(hi),end=mapped(lo),keys=times.map { MosaicRegionKey(mapped(it),evaluator.boxAt(it)) }.sortedBy { it.time })
                }
            },
            videoEffects=appearance.videoEffects.mapNotNull { entry ->
                val lo=maxOf(start,entry.sourceStart); val hi=minOf(end,entry.sourceEnd)
                if(hi<=lo) null else entry.copy(sourceStart=mapped(hi),sourceEnd=mapped(lo))
            }, keys=mappedKeys,panZoomStart=if(panA!=null&&panB!=null)minOf(panA,panB)else null,
            panZoomEnd=if(panA!=null&&panB!=null)maxOf(panA,panB)else null,volume=0f,fadeIn=0.0,fadeOut=0.0))
}

data class AudioGainKey(val sourceTime: Double, val gain: Float)

class AudioGainEvaluator(private val fallback: Float, keys: List<AudioGainKey>) {
    private val sorted=keys.filter { it.sourceTime.isFinite() && it.gain.isFinite() }
        .distinctBy { it.sourceTime }.sortedBy { it.sourceTime }
    fun gainAt(sourceTime: Double): Float {
        if(sorted.isEmpty())return fallback.coerceIn(0f,2f)
        var low=0;var high=sorted.size
        while(low<high){val mid=(low+high) ushr 1;if(sorted[mid].sourceTime<=sourceTime)low=mid+1 else high=mid}
        if(low==0)return sorted.first().gain.coerceIn(0f,2f)
        if(low==sorted.size)return sorted.last().gain.coerceIn(0f,2f)
        val a=sorted[low-1];val b=sorted[low]
        val f=((sourceTime-a.sourceTime)/(b.sourceTime-a.sourceTime)).toFloat().coerceIn(0f,1f)
        return (a.gain+(b.gain-a.gain)*f).coerceIn(0f,2f)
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
    val gainKeys: List<AudioGainKey> = emptyList(),
    val speed: Double = 1.0,
    val originalClipId:String? = null,
    val noiseThreshold:Float=0f,
    val pitchSemitones:Float=0f,
    val voice:Boolean=false,
    val duckUnderVoice:Boolean=false,
) {
    fun gainEvaluator() = AudioGainEvaluator(volume,gainKeys)
    fun withGainKey(sourceTime:Double,gain:Float):AudioLayer {
        if(!sourceTime.isFinite()||sourceTime !in sourceStart..sourceEnd||!gain.isFinite())return this
        return copy(gainKeys=(gainKeys.filterNot { abs(it.sourceTime-sourceTime)<.001 }+
            AudioGainKey(sourceTime,gain.coerceIn(0f,2f))).sortedBy { it.sourceTime })
    }
    val playbackSpeed: Double get() = speed.takeIf { it.isFinite() }?.coerceIn(.25,4.0) ?: 1.0
    val duration: Double get() = (sourceEnd - sourceStart).coerceAtLeast(0.0)/playbackSpeed
    fun sourceAt(time:Double) = sourceStart+(time-start).coerceIn(0.0,duration)*playbackSpeed
    val end: Double get() = start + duration
    fun split(time: Double): Pair<AudioLayer, AudioLayer>? {
        if (time <= start + 0.05 || time >= end - 0.05) return null
        val source = sourceAt(time)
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
    val sourceAudioEnabled:Boolean=false,
    val placementKeys:List<ClipMotionKey> = emptyList(),
) { val end: Double get() = start + clip.duration }

data class ExportOptions(val height: Int = 1080, val fpsLimit: Int = 0, val bitrateMbps: Int = 12,
                         val codec: String = "h264", val colorMode:String="sdr") {
    fun qualityPreset(tier: String): ExportOptions {
        val balanced = when (height) { 2160 -> 45; 720 -> 8; else -> 12 }
        val rate = when (tier) { "small" -> balanced * 0.55; "high" -> balanced * 1.6; else -> balanced.toDouble() }
        return copy(bitrateMbps = rate.toInt().coerceIn(4, 80))
    }
}

enum class SnapStrength(val radiusDp: Float) { OFF(0f), WEAK(5f), NORMAL(8f), STRONG(12f) }

/** 화면 dp 기반 스냅 허용 범위를 사용하고 빠른 이동은 스냅하지 않습니다. */
fun snapTimelineTime(raw: Double, anchors: List<Double>, secondsPerPixel: Double, density: Float,
                     speedPixelsPerSecond: Float, strength: SnapStrength): Double {
    if (!raw.isFinite() || secondsPerPixel <= 0 || strength == SnapStrength.OFF ||
        abs(speedPixelsPerSecond) > 450f * density) return raw
    val tolerance = secondsPerPixel * strength.radiusDp * density
    return anchors.filter { it.isFinite() }.minByOrNull { abs(it - raw) }?.takeIf { abs(it - raw) <= tolerance } ?: raw
}

/** One drag owns one latch; threshold is in dp, not seconds. */
internal class TimelineSnapLatch {
    var latched: Double? = null
        private set
    private var fast = false
    fun reset() { latched = null; fast = false }
    fun resolve(raw: Double, anchors: List<Double>, secondsPerPixel: Double, density: Float,
                velocity: Float, strength: SnapStrength): Double {
        if (!raw.isFinite() || secondsPerPixel <= 0 || density <= 0 || strength == SnapStrength.OFF) {
            reset(); return raw
        }
        val speed = abs(velocity) / density
        if (speed >= 600f) fast = true else if (speed in 0.01f..350f) fast = false
        if (fast) { latched = null; return raw }
        val tolerance = secondsPerPixel * strength.radiusDp * density
        latched?.let { if (it in anchors && abs(raw-it) <= tolerance*2) return it }
        latched = anchors.filter { it.isFinite() }.minByOrNull { abs(raw-it) }?.takeIf { abs(raw-it) <= tolerance }
        return latched ?: raw
    }
}

internal fun layerCursorAnchors(cursor: Double, length: Double, duration: Double): List<Double> =
    listOf(cursor, cursor-length).filter { it.isFinite() && it >= 0 && it+length <= duration+1e-7 }.distinct()

/** 선택한 행에 복제하고, 같은 행에서 충돌하는 후속 클립만 이동합니다. */
fun EditProject.duplicateAudio(id: String): EditProject {
    val source = audio.firstOrNull { it.id == id } ?: return this
    val lane = editorLanes().firstOrNull { row -> row.entries.any { it.id == id } } ?: return this
    val state = tracks.states[lane.id]
    if (state?.locked == true || state?.hidden == true || source.originalClipId != null) return this

    val tolerance = 0.000001
    if (!duration.isFinite() || lane.entries.any {
            !it.start.isFinite() || !it.end.isFinite() || it.start < 0 || it.end > duration + tolerance
        }) return this

    var occupiedUntil = source.end + source.duration
    if (occupiedUntil > duration + tolerance) return this
    val byId = audio.associateBy { it.id }
    val shifted = mutableMapOf<String, AudioLayer>()
    for (entry in lane.entries.dropWhile { it.id != id }.drop(1)) {
        if (entry.start >= occupiedUntil - tolerance) break
        val next = byId[entry.id] ?: return this
        if (next.originalClipId != null) return this
        val moved = next.copy(start = occupiedUntil)
        if (moved.end > duration + tolerance) return this
        shifted[next.id] = moved
        occupiedUntil = moved.end
    }

    val duplicate = source.copy(id = UUID.randomUUID().toString().uppercase(), start = source.end)
    val frozenTracks = freezeTracks()
    return copy(
        audio = audio.flatMap { item ->
            if (item.id == id) listOf(item, duplicate) else listOf(shifted[item.id] ?: item)
        },
        tracks = frozenTracks.copy(assignments = frozenTracks.assignments + (duplicate.id to lane.id))
    )
}

fun EditProject.timelineAnchors(): List<Double> = buildList {
    add(0.0); var t = 0.0
    for (clip in clips) {
        for (key in clip.appearance.keys) if (key.sourceTime in clip.start..clip.end)
            add(t + clip.timeMap.localAt(key.sourceTime))
        t += clip.duration; add(t)
    }
    overlays.forEach { layer -> add(layer.start); add(layer.end); addAll(layer.keyframes.map { it.time }) }
    audio.forEach { layer -> add(layer.start); add(layer.end)
        layer.gainKeys.filter { it.sourceTime in layer.sourceStart..layer.sourceEnd }.forEach { add(layer.start+(it.sourceTime-layer.sourceStart)/layer.playbackSpeed) }
    }
    videoLayers.forEach { add(it.start); add(it.end) }
}.distinct().sorted()
