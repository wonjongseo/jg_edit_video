package com.jongseowon.frameeditor.model

import java.util.UUID

data class OriginalVideoSource(val uri: String, val mediaUri: String?, val device: String, val size: Long, val modified: Long, val name: String) {
    val identity: String get() = mediaUri ?: uri
}

data class EditClip(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val fileName: String,
    val start: Double = 0.0,
    val end: Double,
    val speed: Double = 1.0,
    val sourceDuration: Double,
    val appearance: ClipAppearance = ClipAppearance(),
    val isImage: Boolean = false,
    val derivedEditLabel: String? = null,
    val speedCurve: ClipSpeedCurve? = null,
    val originalAudioDetached: Boolean = false,
    val interpolationOriginalFile:String?=null,
    val originalVideoSource: OriginalVideoSource? = null,
    val splitFragment: Boolean = false,
) {
    val suppressOriginalDeletionForFragment: Boolean get() = splitFragment || start > .001 || end < sourceDuration - .001
    val timeMap by lazy { ClipTimeMap(start,end,speed,speedCurve) }
    val duration: Double get() = timeMap.duration
}

data class TextOverlay(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val text: String,
    val x: Float = 0.5f,
    val y: Float = 0.5f,
    val color: Long = 0xFFFFFFFF,
    val fontSize: Float = 24f,
    val start: Double = 0.0,
    val end: Double = 3.0,
    val style: String = "default",
    val font: String = "system",
    val alignment: String = "center",
    val animationIn: String = "none",
    val animationOut: String = "none",
    val animationLoop: String = "none",
    val keyframes: List<TextKeyframe> = emptyList(),
    val scale: Float = 1f,
    val imageFile: String? = null,
    val sticker: Boolean = imageFile != null,
    val drawing: DrawingDocument? = null,
    val fitExplicitLines: Boolean = false,
    val design: TextDesign = TextDesign(),
    val subtitleGroup:String?=null,
    val subtitleSourceId:String?=null,
    val subtitleLanguage:String?=null,
    val subtitleHidden:Boolean=false,
    val subtitleLocked:Boolean=false,
) {
    // Snapshot lists are immutable by contract. Sort only once per overlay revision.
    internal val orderedPoseKeys by lazy(LazyThreadSafetyMode.PUBLICATION) { keyframes.sortedBy { it.time } }
}

/** Optional text overrides preserve existing style presets when unset. */
data class TextDesign(
    val background: Long? = null,
    val lineSpacing: Float = 0f,
    val outlineColor: Long = 0xFF000000L,
    val outlineWidth: Float = 0f,
    val shadowColor: Long = 0xFF000000L,
    val shadowRadius: Float = 0f,
    val shadowDistance: Float = 2f,
    val bold: Boolean? = null,
    val italic: Boolean = false,
    val letterSpacing:Float = 0f,
    val gradientEnd:Long?=null,
    val gradientAngle:Float=0f,
    val curve:Float=0f,
    val backgroundGradientEnd:Long?=null,
    val backgroundGradientAngle:Float=0f,
    val backgroundBorderColor:Long=0xFFFFFFFFL,
    val backgroundBorderWidth:Float=0f,
)

data class TextPosition(val x:Float=.5f,val y:Float=.5f)

data class EditProject(
    val id: String = UUID.randomUUID().toString().uppercase(),
    val schemaVersion: Int = 1,
    val name: String = "새 프로젝트",
    val createdAt: String,
    val modifiedAt: String = createdAt,
    val clips: List<EditClip>,
    val overlays: List<TextOverlay> = emptyList(),
    val audio: List<AudioLayer> = emptyList(),
    val videoLayers: List<VideoLayer> = emptyList(),
    val exportOptions: ExportOptions = ExportOptions(),
    val proxySources: Set<String> = emptySet(),
    val canvasRatio: String = "source",
    val multicamGroups: List<MulticamGroup> = emptyList(),
    val defaultTextPosition:TextPosition = TextPosition(),
    val recentTemplateId:String = "basic",
    val tracks:TimelineTracks=TimelineTracks(),
    val compoundGroups:List<CompoundGroup> = emptyList(),
) {
    val duration: Double get() = clips.sumOf(EditClip::duration)
}

// 원본 시간/프로젝트 시간 변환에 사용되는 읽기 전용 누적 구간 색인.
class MainClipIndex(val clips: List<EditClip>) {
    private val starts = DoubleArray(clips.size + 1)
    private val ids = clips.mapIndexed { index, clip -> clip.id to index }.toMap()
    init { clips.forEachIndexed { index, clip -> starts[index + 1] = starts[index] + clip.duration } }
    val duration: Double get() = starts.last()
    fun start(id: String): Double? = ids[id]?.let { starts[it] }
    fun next(id: String): EditClip? = ids[id]?.let { clips.getOrNull(it + 1) }
    data class Location(val clip: EditClip, val time: Double, val source: Double)
    fun locate(time: Double): Location? {
        if (clips.isEmpty() || !time.isFinite()) return null
        val t = time.coerceIn(0.0, duration)
        var low = 0; var high = clips.lastIndex
        while (low < high) {
            val mid = (low + high) / 2
            if (starts[mid + 1] <= t) low = mid + 1 else high = mid
        }
        val clip = clips[low]
        return Location(clip, t, clip.timeMap.sourceAt(t-starts[low]))
    }
    fun global(id: String, source: Double): Double? {
        val index = ids[id] ?: return null
        val clip = clips[index]
        return starts[index] + clip.timeMap.localAt(source)
    }
}

data class ProjectSnapshot(val clips: List<EditClip>, val overlays: List<TextOverlay>?, val audio: List<AudioLayer>? = null, val videoLayers: List<VideoLayer>? = null, val exportOptions: ExportOptions? = null, val canvasRatio: String? = null, val multicamGroups:List<MulticamGroup>?=null,val defaultTextPosition:TextPosition?=null,val recentTemplateId:String?=null,val tracks:TimelineTracks?=null,val proxySources:Set<String>?=null,val compoundGroups:List<CompoundGroup>?=null) {
    // 기존 clips 배열 이력은 오늘의 텍스트를 삭제하지 않습니다.
    fun applyTo(project: EditProject) = project.copy(clips = clips, overlays = overlays ?: project.overlays, audio = audio ?: project.audio, videoLayers = videoLayers ?: project.videoLayers, exportOptions = exportOptions ?: project.exportOptions, canvasRatio = canvasRatio ?: project.canvasRatio, multicamGroups=multicamGroups?:project.multicamGroups,defaultTextPosition=defaultTextPosition?:project.defaultTextPosition,recentTemplateId=recentTemplateId?:project.recentTemplateId,tracks=tracks?:project.tracks,proxySources=proxySources?:project.proxySources,compoundGroups=compoundGroups?:project.compoundGroups)
    companion object { fun of(project: EditProject) = ProjectSnapshot(project.clips, project.overlays, project.audio, project.videoLayers, project.exportOptions, project.canvasRatio,project.multicamGroups,project.defaultTextPosition,project.recentTemplateId,project.tracks,project.proxySources,project.compoundGroups) }
}

data class TextPose(val x: Float, val y: Float, val scale: Float = 1f, val rotation: Float = 0f, val opacity: Float = 1f)
data class TextKeyframe(val time: Double, val pose: TextPose)

fun TextOverlay.poseAt(time: Double): TextPose {
    val fallback = TextPose(x, y, scale = scale.takeIf { it.isFinite() }?.coerceIn(0.35f, if (sticker) 10f else 2f) ?: 1f)
    val keys = orderedPoseKeys
    if (keys.isEmpty() || !time.isFinite()) return fallback
    // Legacy malformed NaN timestamps retain the previous linear lookup behavior.
    if (keys.last().time.isNaN()) {
        val from = keys.lastOrNull { it.time <= time } ?: return keys.first().pose
        val to = keys.firstOrNull { it.time > time } ?: return from.pose
        return interpolateTextPose(from, to, time)
    }
    var low = 0
    var high = keys.size
    while (low < high) {
        val mid = (low + high) ushr 1
        if (keys[mid].time <= time) low = mid + 1 else high = mid
    }
    if (low == 0) return keys.first().pose
    val from = keys[low - 1]
    val to = keys.getOrNull(low) ?: return from.pose
    return interpolateTextPose(from, to, time)
}

private fun interpolateTextPose(from: TextKeyframe, to: TextKeyframe, time: Double): TextPose {
    val fraction = ((time - from.time) / (to.time - from.time)).toFloat().coerceIn(0f, 1f)
    fun lerp(a: Float, b: Float) = a + (b - a) * fraction
    return TextPose(lerp(from.pose.x, to.pose.x), lerp(from.pose.y, to.pose.y), lerp(from.pose.scale, to.pose.scale),
        lerp(from.pose.rotation, to.pose.rotation), lerp(from.pose.opacity, to.pose.opacity))
}

// 네 모서리의 실제 화면 좌표에서 대각선 방향으로 드래그를 투영합니다.
data class TextPreviewCorner(val x: Float, val y: Float, val centerX: Float, val centerY: Float) {
    fun resizeFactor(dx: Float, dy: Float, minimumSpan: Float): Float {
        val vx = x - centerX; val vy = y - centerY
        val length = kotlin.math.sqrt(vx * vx + vy * vy)
        if (!dx.isFinite() || !dy.isFinite() || !length.isFinite() || length <= 0f) return 1f
        val projected = (dx * vx + dy * vy) / length
        if (!projected.isFinite() || !minimumSpan.isFinite()) return 1f
        return (1f + projected / maxOf(1f, minimumSpan, length)).coerceAtLeast(0.05f)
    }
}

// 일반 크기 변경은 새 키를 추가하지 않고 현재 크기와 기존 크기 키만 보정합니다.
fun TextOverlay.resizedFromCorner(factor: Float, time: Double): TextOverlay {
    if (!factor.isFinite() || factor <= 0f || !time.isFinite() || kotlin.math.abs(factor - 1f) < 0.000001f) return this
    val current = poseAt(time).scale
    if (!current.isFinite()) return this
    val maxScale = if (sticker) 10f else 2f
    val next = (current * factor).coerceIn(0.35f, maxScale)
    val delta = next - current
    if (kotlin.math.abs(delta) < 0.000001f) return this
    return copy(scale = next, keyframes = keyframes.map { key ->
        key.copy(pose = key.pose.copy(scale = (key.pose.scale + delta).coerceIn(0.35f, maxScale)))
    })
}

fun TextOverlay.withKey(time: Double, pose: TextPose): TextOverlay {
    if (!time.isFinite() || time < start || time > end) return this
    val safe = TextPose(pose.x.coerceIn(0f, 1f), pose.y.coerceIn(0f, 1f), pose.scale.coerceIn(0.35f, if (sticker) 10f else 2f),
        pose.rotation.coerceIn(-360f, 360f), pose.opacity.coerceIn(0f, 1f))
    return copy(keyframes = (keyframes.filter { kotlin.math.abs(it.time - time) > 0.001 } + TextKeyframe(time, safe)).sortedBy { it.time })
}

fun TextOverlay.moveBy(delta: Double, duration: Double): TextOverlay {
    if (!delta.isFinite() || !duration.isFinite() || end <= start || end - start > duration) return this
    val nextStart = (start + delta).coerceIn(0.0, duration - (end - start))
    val shift = nextStart - start
    return copy(start = nextStart, end = end + shift, keyframes = keyframes.map { it.copy(time = it.time + shift) })
}

data class TextAnimationPose(val alpha: Float, val scale: Float, val x: Float, val y: Float)
fun TextOverlay.animationPose(time: Double, suppress: Boolean = false): TextAnimationPose {
    val span = minOf(0.5, (end - start).coerceAtLeast(0.001) / 2)
    val incoming = ((time - start) / span).coerceIn(0.0, 1.0).toFloat()
    val outgoing = ((end - time) / span).coerceIn(0.0, 1.0).toFloat()
    val phase = (time - start).coerceAtLeast(0.0) * 2 * Math.PI
    var alpha = 1f; var scale = 1f; var dx = 0f; var dy = 0f
    fun apply(kind: String, progress: Float) { when (kind) {
        "fade" -> alpha *= progress; "zoom" -> scale *= 0.3f + 0.7f * progress
        "left" -> dx -= 0.18f * (1 - progress); "right" -> dx += 0.18f * (1 - progress)
        "up" -> dy -= 0.18f * (1 - progress); "down" -> dy += 0.18f * (1 - progress)
    } }
    if (!suppress) {
        apply(animationIn, incoming); apply(animationOut, outgoing)
        when (animationLoop) {
            "pulse" -> scale *= 1f + 0.1f * kotlin.math.sin(phase).toFloat()
            "float" -> dy += 0.025f * kotlin.math.sin(phase).toFloat()
            "blink" -> alpha *= 0.65f + 0.35f * kotlin.math.sin(phase).toFloat()
        }
    }
    return TextAnimationPose(alpha, scale, dx, dy)
}

object ProjectCanvasRatios {
    val choices=linkedMapOf("source" to null, "16:9" to 16.0/9, "9:16" to 9.0/16, "1:1" to 1.0,
        "4:3" to 4.0/3, "3:4" to 3.0/4, "4:5" to 4.0/5, "5:4" to 5.0/4, "2.35:1" to 2.35, "21:9" to 21.0/9)
    private fun customValue(id:String):Double?{
        val parts=id.split(":")
        if(parts.size!=2||parts.any{it.length !in 1..4||it.any{c->c !in '0'..'9'}})return null
        val w=parts[0].toIntOrNull()?.takeIf{it in 1..1000}?:return null
        val h=parts[1].toIntOrNull()?.takeIf{it in 1..1000}?:return null
        return (w.toDouble()/h).takeIf{it in .25..4.0}
    }
    fun value(id:String):Double?=choices[id]?:customValue(id)
    fun normalized(id:String)=when{
        id in choices->id
        customValue(id)!=null->id.split(":").joinToString(":"){it.toInt().toString()}
        else->"source"
    }
    fun dimensions(shortSide:Int, ratio:Double):Pair<Int,Int>{
        val r=ratio.takeIf { it.isFinite()&&it>0 }?.coerceIn(.25,4.0)?:16.0/9
        fun even(n:Double)=((n/2).toInt().coerceAtLeast(1)*2).coerceAtMost(7680)
        val rawWidth=if(r>=1)shortSide*r else shortSide.toDouble()
        val rawHeight=if(r>=1)shortSide.toDouble() else shortSide/r
        val scale=minOf(1.0,7680.0/maxOf(rawWidth,rawHeight))
        return even(rawWidth*scale) to even(rawHeight*scale)
    }
}

/** Split independent text/sticker layers without changing the underlying timeline. */
fun TextOverlay.splitAt(time:Double):Pair<TextOverlay,TextOverlay>? {
    if(!time.isFinite() || time<=start+.05 || time>=end-.05) return null
    val pose=poseAt(time)
    val leftKeys=if(keyframes.isEmpty())emptyList() else (keyframes.filter { it.time<time-.001 }+TextKeyframe(time,pose)).sortedBy { it.time }
    val rightKeys=if(keyframes.isEmpty())emptyList() else (listOf(TextKeyframe(time,pose))+keyframes.filter { it.time>time+.001 }).sortedBy { it.time }
    return copy(end=time,keyframes=leftKeys,animationOut="none") to
        copy(id=UUID.randomUUID().toString().uppercase(),start=time,keyframes=rightKeys,animationIn="none")
}

/** 그리기는 기존 프로젝트 시간에서 살아남은 원본 프레임의 새 시간으로 이동합니다. */
internal fun EditProject.followDrawingFrames(previous: EditProject): EditProject {
    if(previous.overlays.none{it.drawing!=null})return this
    if(clips.map{it.copy(appearance=ClipAppearance())}==previous.clips.map{it.copy(appearance=ClipAppearance())})return this
    val oldIndex=MainClipIndex(previous.clips)
    val newIndex=MainClipIndex(clips)
    val oldIds=previous.clips.map{it.id}.toSet()
    data class Span(val lo:Double,val hi:Double,val map:(Double)->Double)
    val spans=mutableListOf<Span>()
    val eps=.000001
    for(old in previous.clips){
        val i=clips.indexOfFirst{it.id==old.id}
        if(i<0 || old.duration<=eps)continue
        val first=clips[i]
        val from=oldIndex.start(old.id)?:continue
        if(first.fileName!=old.fileName){
            val target=newIndex.start(first.id)?:continue
            spans+=Span(from,from+old.duration){target+(it-from)*first.duration/old.duration}
            continue
        }
        val parts=mutableListOf(first)
        if(first.start>old.start+eps || first.end<old.end-eps){
            var last=first.end
            for(candidate in clips.drop(i+1)){
                if(candidate.id !in oldIds && candidate.isImage && candidate.fileName!=old.fileName)continue
                if(candidate.id in oldIds || candidate.fileName!=old.fileName || candidate.start<last-eps || candidate.end>old.end+eps)break
                parts+=candidate;last=candidate.end
            }
        }
        for(part in parts){
            val target=newIndex.start(part.id)?:continue
            val low=maxOf(old.start,part.start);val high=minOf(old.end,part.end)
            if(high-low<=eps)continue
            spans+=Span(from+old.timeMap.localAt(low),from+old.timeMap.localAt(high)){
                target+part.timeMap.localAt(old.timeMap.sourceAt(it-from))
            }
        }
    }
    val ordered=spans.sortedBy{it.lo}
    val groups=mutableListOf<MutableList<Span>>()
    for(span in ordered){
        val group=groups.lastOrNull()
        val last=group?.lastOrNull()
        if(group!=null && last!=null && kotlin.math.abs(last.hi-span.lo)<eps && kotlin.math.abs(last.map(last.hi)-span.map(span.lo))<eps)group.add(span)
        else groups.add(mutableListOf(span))
    }
    val drawings=previous.overlays.filter{it.drawing!=null}.associateBy{it.id}
    val replacement=drawings.mapValues{(_,item)->
        val pieces=mutableListOf<TextOverlay>()
        for(group in groups){
            val lo=maxOf(item.start,group.first().lo);val hi=minOf(item.end,group.last().hi)
            if(hi-lo<=eps)continue
            fun map(t:Double):Double {
                val span=group.firstOrNull{t<=it.hi+eps}?:group.last()
                return span.map(t.coerceIn(span.lo,span.hi))
            }
            val start=map(lo);val end=map(hi)
            if(end-start<=eps)continue
            val full=kotlin.math.abs(lo-item.start)<eps&&kotlin.math.abs(hi-item.end)<eps
            if(full && kotlin.math.abs(start-item.start)<eps && kotlin.math.abs(end-item.end)<eps &&
                item.keyframes.all{kotlin.math.abs(map(it.time)-it.time)<eps}) {
                pieces+=item;continue
            }
            val keys=if(item.keyframes.isEmpty())emptyList()else if(full)item.keyframes.map{it.copy(time=map(it.time))}.distinctBy{it.time}
                else (listOf(TextKeyframe(lo,item.poseAt(lo)))+item.keyframes.filter{it.time>lo&&it.time<hi}+TextKeyframe(hi,item.poseAt(hi))).map{it.copy(time=map(it.time))}
            pieces+=item.copy(id=if(pieces.isEmpty())item.id else UUID.randomUUID().toString().uppercase(),start=start,end=end,keyframes=keys)
        }
        pieces
    }
    return copy(overlays=overlays.flatMap{item->replacement[item.id]?:listOf(item)})
}

/** Translate existing keyed positions by the same offset rather than resetting motion. */
internal fun TextOverlay.withBasePosition(x:Float,y:Float):TextOverlay {
    val nx=x.coerceIn(0f,1f);val ny=y.coerceIn(0f,1f)
    val dx=nx-this.x;val dy=ny-this.y
    return copy(x=nx,y=ny,keyframes=keyframes.map{k->k.copy(pose=k.pose.copy(x=(k.pose.x+dx).coerceIn(0f,1f),y=(k.pose.y+dy).coerceIn(0f,1f)))})
}
