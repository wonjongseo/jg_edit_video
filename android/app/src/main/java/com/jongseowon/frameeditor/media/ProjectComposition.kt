package com.jongseowon.frameeditor.media

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.net.Uri
import androidx.media3.common.C
import androidx.media3.common.Effect
import androidx.media3.common.MediaItem
import androidx.media3.common.OverlaySettings
import androidx.media3.common.VideoCompositorSettings
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.common.audio.SpeedProvider
import androidx.media3.common.audio.SonicAudioProcessor
import androidx.media3.common.util.Size
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.*
import androidx.media3.transformer.*
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.*
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/** 미리보기 및 출력의 Media3 합성·효과 시간축을 공유합니다. */
@UnstableApi
object ProjectComposition {
    private fun Double.us() = (this * 1_000_000).roundToLong().coerceAtLeast(1)
    private data class CompositedLayer(val clip: EditClip, val start: Double, val end: Double,
                                      val x: Float, val y: Float, val scale: Float, val opacity: Float,
                                      val dissolve: Boolean = false, val reverse: Boolean = false, val layout: LayoutCell? = null,
                                      val transitionWindow:TransitionWindow?=null,val placementKeys:List<ClipMotionKey> = emptyList())
    fun build(project: EditProject, repository: ProjectRepository, preview: Boolean): Composition {
        require(project.clips.isNotEmpty())
        val duration = project.duration
        val outputSize = repository.canvasSize(project, if (preview) 720 else project.exportOptions.height)
        val visibleLayers = project.visibleVideoLayers().filter { it.start >= 0 && it.start < duration && it.clip.duration > 0 }
            .map { CompositedLayer(it.clip, it.start, minOf(it.end, duration), it.x, it.y, it.scale, it.opacity, layout = it.layout,placementKeys=it.placementKeys) }
        // 메인 시간축은 불변. 전환 경계 전/후의 반대편 소스만 별도 영상 트랙으로 합성.
        val timings=resolvedTransitions(project.clips)
        val mainWindows=mutableMapOf<String,MutableList<TransitionWindow>>()
        val transitions=mutableListOf<CompositedLayer>()
        var offset=0.0
        for(i in 0 until project.clips.lastIndex){
            val left=project.clips[i];val right=project.clips[i+1]
            offset+=left.duration
            val timing=timings[i]?:continue
            val before=timing.before;val after=timing.after
            if(before>=.001){
                val headLength=minOf(before,right.duration)
                // 반대편 원본이 더 짧으면 양쪽 사용 가능 구간으로 제한한다.
                val head=right.copy(end=right.timeMap.sourceAt(headLength),appearance=right.appearance.copy(animationIn="none",animationOut="none",transition="none"))
                val start=offset-headLength
                val window=TransitionWindow(timing,0.0,headLength,before-headLength,true,true)
                transitions+=CompositedLayer(head,start,offset,.5f,.5f,1f,1f,true,false,transitionWindow=window)
                mainWindows.getOrPut(left.id){mutableListOf()}.add(TransitionWindow(timing,left.duration-headLength,left.duration,before-headLength,false,false))
            }
            if(after>=.001){
                val tailLength=minOf(after,left.duration)
                val tail=left.copy(start=left.timeMap.sourceAt(left.duration-tailLength),appearance=left.appearance.copy(animationIn="none",animationOut="none",transition="none"))
                transitions+=CompositedLayer(tail,offset,offset+tailLength,.5f,.5f,1f,1f,true,true,transitionWindow=TransitionWindow(timing,0.0,tailLength,before,false,true))
                mainWindows.getOrPut(right.id){mutableListOf()}.add(TransitionWindow(timing,0.0,tailLength,before,true,false))
            }
        }
        val visualTracks = mutableListOf<MutableList<CompositedLayer>>()
        // 최근 PIP를 위에, 전환 트랙을 아래에 배치합니다.
        if(project.tracks.order.isNotEmpty()){
            val ids=project.videoLayers.associate{it.clip.id to it.id}
            visibleLayers.groupBy{project.trackId(ids[it.clip.id].orEmpty())?:it.clip.id}.values.forEach{visualTracks.add(it.toMutableList())}
        }else for (layer in visibleLayers) {
            val track = visualTracks.firstOrNull { list -> list.none{other->layer.start<other.end&&other.start<layer.end} }
                ?: mutableListOf<CompositedLayer>().also { visualTracks.add(it) }
            track.add(layer)
        }
        if (transitions.isNotEmpty()&&project.tracks.states["main"]?.hidden!=true) visualTracks.add(transitions)
        require(visualTracks.size <= 5) { "동시에 재생되는 영상 레이어가 너무 많습니다." }
        val sequences = mutableListOf<EditedMediaItemSequence>()
        for (track in visualTracks) {
            val builder = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_VIDEO))
            var cursor = 0.0
            for (layer in track.sortedBy { it.start }) {
                if (layer.start - cursor > .000001) builder.addGap((layer.start - cursor).us())
                val length = layer.end - layer.start
                sequencesCheck(length)
                val clip = layer.clip.copy(end = layer.clip.timeMap.sourceAt(length))
                val cell = layer.layout
                val dimensions = if (cell != null) Size(((outputSize.width * cell.width / 2).toInt().coerceAtLeast(1) * 2),
                    ((outputSize.height * cell.height / 2).toInt().coerceAtLeast(1) * 2)) else outputSize
                builder.addItem(clipItem(clip, if (preview) repository.previewFile(project, clip) else repository.mediaFile(project, clip), true,
                    dimensions, fill = if(layer.dissolve)clip.appearance.fillCanvas else cell?.fill == true,lutFile=clip.appearance.lutFile?.let{repository.assetFile(project,it)},
                    backdrop=clip.appearance.backdrop.takeIf{layer.dissolve},backdropFile=clip.appearance.backdrop?.imageFile?.takeIf{layer.dissolve}?.let{repository.assetFile(project,it)},
                    transitionWindows=listOfNotNull(layer.transitionWindow?.shifted(layer.start))))
                cursor = layer.end
            }
            if (duration - cursor > .000001) builder.addGap((duration - cursor).us())
            sequences.add(builder.build())
        }
        // Media3의 첫 입력은 상단이며 빈 구간은 투명하게 처리합니다.
        val main = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO, C.TRACK_TYPE_VIDEO))
        // 모든 메인 클립에 동일한 캔버스 종횡비를 사용합니다.
        val masterCutIds=project.multicamGroups.filter{it.masterCue(project)!=null}.flatMap{it.cuts.map{c->c.id}}.toSet()
        var mainOffset=0.0
        project.clips.forEachIndexed { i, clip ->
            val appearance = clip.appearance
            val adjusted = clip.copy(originalAudioDetached=clip.originalAudioDetached||clip.id in masterCutIds,appearance = appearance.copy(
                animationIn = if (i > 0 && appearance.animationIn == "fade") "none" else appearance.animationIn,
                animationOut = if (i < project.clips.lastIndex && appearance.animationOut == "fade") "none" else appearance.animationOut
            ))
            main.addItem(clipItem(adjusted, if (preview) repository.previewFile(project, clip) else repository.mediaFile(project, clip), false, outputSize, fill = adjusted.appearance.fillCanvas, hideVideo=project.tracks.states["main"]?.hidden==true, hideOriginal=project.tracks.states["original"]?.hidden==true,lutFile=adjusted.appearance.lutFile?.let{repository.assetFile(project,it)},
                backdrop=adjusted.appearance.backdrop,backdropFile=adjusted.appearance.backdrop?.imageFile?.let{repository.assetFile(project,it)},transitionWindows=mainWindows[clip.id].orEmpty().map{it.shifted(mainOffset)}))
            mainOffset+=clip.duration
        }
        sequences.add(main.build())
        sequences.addAll(audioTracks(project, repository))
        val composition = Composition.Builder(sequences).setHdrMode(if(!preview&&project.exportOptions.colorMode!="sdr") Composition.HDR_MODE_KEEP_HDR else Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL)
        if (visualTracks.isNotEmpty()) {
            // 각 물리 트랙은 일반적으로 겹치지 않습니다. 시간 색인을 한 번 생성해
            // 긴 프로젝트에서 모든 이전 레이어를 프레임마다 순회하지 않습니다.
            val ordered = visualTracks.map { it.sortedBy { layer -> layer.start } }
            val opacityEvaluators=visibleLayers.associate{it.clip.id to it.clip.appearance.motionEvaluator()}
            val placements=visibleLayers.filter{it.layout==null&&it.placementKeys.isNotEmpty()}.associate{it.clip.id to ClipMotionEvaluator(ClipPose(x=it.x,y=it.y,scale=it.scale,opacity=it.opacity),it.placementKeys)}
            val nonOverlapping = ordered.map { track -> track.zipWithNext().all { (a,b) -> a.end <= b.start } }
            composition.setVideoCompositorSettings(object : VideoCompositorSettings {
                override fun getOutputSize(inputSizes: List<Size>): Size = outputSize
                override fun getOverlaySettings(inputId: Int, presentationTimeUs: Long): OverlaySettings {
                    if (inputId >= visualTracks.size) return StaticOverlaySettings.Builder().build()
                    val t = presentationTimeUs / 1_000_000.0
                    val track = ordered[inputId]
                    val candidate = if (nonOverlapping[inputId]) {
                        var lo = 0; var hi = track.size
                        while (lo < hi) {
                            val mid = (lo+hi) ushr 1
                            if (track[mid].start <= t) lo = mid+1 else hi = mid
                        }
                        track.getOrNull(lo-1)?.takeIf { t < it.end }
                    } else visualTracks[inputId].firstOrNull { t >= it.start && t < it.end }
                    val layer = candidate
                        ?: return StaticOverlaySettings.Builder().setAlphaScale(0f).build()
                    val fraction = ((t - layer.start) / (layer.end - layer.start)).toFloat().coerceIn(0f, 1f)
                    val placement=placements[layer.clip.id]?.poseAt(layer.clip.timeMap.sourceAt(t-layer.start))
                    val alpha = if(layer.transitionWindow!=null)1f else (if (layer.dissolve) (if (layer.reverse) 1f - fraction else fraction) else placement?.opacity?:layer.opacity)*
                        (opacityEvaluators[layer.clip.id]?.poseAt(layer.clip.timeMap.sourceAt(t-layer.start))?.opacity?:layer.clip.appearance.pose.opacity)*
                        ClipAnimationCatalog.sample(layer.clip.appearance.animationIn,layer.clip.appearance.animationOut,layer.clip.appearance.animationLoop,layer.clip.appearance.animationSeconds,layer.clip.duration,(t-layer.start).coerceIn(0.0,layer.clip.duration)).gain
                    val scale = if (layer.layout != null) 1f else (placement?.scale?:layer.scale).coerceIn(.1f,3f)
                    val x = layer.layout?.x?.toFloat() ?: placement?.x ?: layer.x
                    val y = layer.layout?.y?.toFloat() ?: placement?.y ?: layer.y
                    val position = pipPlacement(x,y,scale)
                    return StaticOverlaySettings.Builder().setAlphaScale(if (position.visible) alpha.coerceIn(0f, 1f) else 0f)
                        .setScale(scale, scale)
                        .setBackgroundFrameAnchor(position.backgroundX,position.backgroundY)
                        .setOverlayFrameAnchor(position.overlayX,position.overlayY).build()
                }
            })
        }
        val effects = mutableListOf<Effect>()
        if (!preview) {
            if (project.exportOptions.fpsLimit > 0) effects.add(FrameDropEffect.createDefaultFrameDropEffect(project.exportOptions.fpsLimit.toFloat()))
            if (project.visibleOverlays().isNotEmpty()) effects.add(OverlayEffect(listOf(ProjectTextOverlay(project.visibleOverlays()) { repository.assetFile(project, it) })))
        }
        return composition.setEffects(Effects(emptyList(), effects)).build()
    }
    /** 자동 편집/자막용 실제 오디오 믹스. 원본과 추가 오디오의 출력 경로를 공유합니다. */
    fun buildAudio(project: EditProject, repository: ProjectRepository): Composition {
        val main = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO))
        val masterCutIds=project.multicamGroups.filter{it.masterCue(project)!=null}.flatMap{it.cuts.map{c->c.id}}.toSet()
        project.clips.forEach { clip ->
            if (clip.isImage) { main.addGap(clip.duration.us()); return@forEach }
            main.addItem(EditedMediaItem.Builder(media(repository.mediaFile(project, clip), clip.start, clip.end))
                .setDurationUs(clip.sourceDuration.us()).setRemoveVideo(true)
                .setSpeed(clipSpeedProvider(clip)).setEffects(Effects(if(project.tracks.states["original"]?.hidden==true||clip.id in masterCutIds)listOf(VolumeEnvelope(0f,0.0,0.0,clip.duration)) else originalAudioEffects(clip), emptyList())).build())
        }
        return Composition.Builder(listOf(main.build()) + audioTracks(project, repository)).build()
    }

    private fun audioTracks(project: EditProject, repository: ProjectRepository): List<EditedMediaItemSequence> {
        val duration = project.duration
        val tracks = mutableListOf<MutableList<AudioLayer>>()
        val masters=if(project.tracks.states["original"]?.hidden==true)emptyList()else project.multicamGroups.mapNotNull{it.masterCue(project)}
        val visible=project.visibleAudio()
        val voiceDuck=VoiceDucking(visible.filter{it.voice&&it.volume>0f}.map{it.start to minOf(it.end,duration)})
        for (layer in (visible+masters).sortedBy { it.start }) {
            if (layer.start < 0 || layer.start >= duration || layer.duration <= .001) continue
            val track = tracks.firstOrNull { it.last().end <= layer.start + .000001 }
                ?: mutableListOf<AudioLayer>().also { tracks.add(it) }
            track.add(layer)
        }
        require(tracks.size <= 8) { "동시에 재생되는 오디오 레이어가 너무 많습니다." }
        val independent=tracks.map { track ->
            val builder = EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO))
            var cursor = 0.0
            for (layer in track) {
                val length = minOf(layer.duration, duration - layer.start)
                val file = repository.assetFile(project, layer.fileName)
                require(file.isFile) { "오디오 파일이 없습니다: ${layer.name}" }
                if (layer.start - cursor > .000001) builder.addGap((layer.start - cursor).us())
                val source = media(file, layer.sourceStart, minOf(layer.sourceEnd,layer.sourceStart + length*layer.playbackSpeed))
                builder.addItem(EditedMediaItem.Builder(source).setDurationUs(layer.sourceDuration.us())
                    .setSpeed(object:SpeedProvider {
                        override fun getSpeed(timeUs:Long)=layer.playbackSpeed.toFloat()
                        override fun getNextSpeedChangeTimeUs(timeUs:Long)=C.TIME_UNSET
                    })
                    .setEffects(Effects(audioEffects(layer.pitchSemitones,VolumeEnvelope(layer.volume, layer.fadeIn, layer.fadeOut, length, layer.gainEvaluator(), layer.sourceStart,layer.playbackSpeed,noiseThreshold=layer.noiseThreshold,
                        duck=if(layer.duckUnderVoice&&!layer.voice&&!voiceDuck.isEmpty)voiceDuck else null,duckStart=layer.start)), emptyList())).build())
                cursor = layer.start + length
            }
            val tail = duration - cursor
            if (tail > .000001) builder.addGap(tail.us())
            builder.build()
        }
        // PIP 원본 오디오는 메인과 독립적인 믹서 입력으로 유지. 이전 프로젝트는 기본 무음.
        val pipTracks=mutableListOf<MutableList<VideoLayer>>()
        for(layer in project.visibleVideoLayers().filter{it.sourceAudioEnabled&&it.clip.appearance.volume>0f&&!it.clip.originalAudioDetached&&it.start>=0&&it.start<duration&&it.clip.duration>.001}.sortedBy{it.start}){
            if(!repository.containsAudio(project,layer.clip))continue
            val track=pipTracks.firstOrNull{it.last().end<=layer.start+.000001}?:mutableListOf<VideoLayer>().also{pipTracks.add(it)}
            track.add(layer)
        }
        require(independent.size+pipTracks.size<=8){"Too many simultaneous audio tracks"}
        return independent+pipTracks.map{track->
            val builder=EditedMediaItemSequence.Builder(setOf(C.TRACK_TYPE_AUDIO));var cursor=0.0
            for(layer in track){
                val length=minOf(layer.clip.duration,duration-layer.start)
                val clip=layer.clip.copy(end=layer.clip.timeMap.sourceAt(length))
                if(layer.start-cursor>.000001)builder.addGap((layer.start-cursor).us())
                builder.addItem(EditedMediaItem.Builder(media(repository.mediaFile(project,clip),clip.start,clip.end))
                    .setDurationUs(clip.sourceDuration.us()).setRemoveVideo(true).setSpeed(clipSpeedProvider(clip))
                    .setEffects(Effects(originalAudioEffects(clip),emptyList())).build())
                cursor=layer.start+length
            }
            if(duration-cursor>.000001)builder.addGap((duration-cursor).us())
            builder.build()
        }
    }

    private fun sequencesCheck(seconds: Double) { require(seconds > 0.0) }
    private fun media(file: File, start: Double, end: Double, imageDuration: Double? = null): MediaItem {
        require(file.isFile) { "프로젝트 미디어가 없습니다: ${file.name}" }
        return MediaItem.Builder().setUri(Uri.fromFile(file))
            .apply { imageDuration?.let { setImageDurationMs((it * 1000).toLong()) } }
            .setClippingConfiguration(MediaItem.ClippingConfiguration.Builder()
                .setStartPositionMs((start * 1000).toLong()).setEndPositionMs((end * 1000).toLong()).build()).build()
    }
    private fun clipSpeedProvider(clip:EditClip):SpeedProvider = object:SpeedProvider {
        private val map=clip.timeMap
        override fun getSpeed(timeUs:Long)=map.rateAt(clip.start+timeUs/1_000_000.0).toFloat()
        override fun getNextSpeedChangeTimeUs(timeUs:Long):Long = map.nextSourceChange(clip.start+timeUs/1_000_000.0)?.let { maxOf(timeUs+1,((it-clip.start)*1_000_000).roundToLong()) }?:C.TIME_UNSET
    }
    private fun clipItem(clip: EditClip, file: File, mute: Boolean, outputSize: Size? = null, fill: Boolean = false, hideVideo:Boolean=false,hideOriginal:Boolean=false,lutFile:File?=null,backdrop:CanvasBackdrop?=null,backdropFile:File?=null,transitionWindows:List<TransitionWindow> = emptyList()): EditedMediaItem {
        val a = clip.appearance
        val effects = mutableListOf<Effect>()
        val crop=a.crop.normalized()
        if(crop!=ClipCrop())effects.add(Crop(crop.left*2-1,crop.right*2-1,1-crop.bottom*2,1-crop.top*2))
        when (a.filter) {
            "mono" -> effects.add(RgbFilter.createGrayscaleFilter())
            "negative" -> effects.add(RgbFilter.createInvertedFilter())
            "warm" -> effects.add(RgbAdjustment.Builder().setRedScale(1.12f).setBlueScale(.82f).build())
            "cool" -> effects.add(RgbAdjustment.Builder().setRedScale(.85f).setBlueScale(1.12f).build())
            else -> { val grade=SharedColorGrades.get(a.filter); if(grade!=null)effects.add(SharedColorGradeEffect(grade)) else AndroidColorPresets.matrix(a.filter)?.let { matrix -> effects.add(RgbMatrix { _, _ -> matrix.copyOf() }) } }
        }
        if (a.brightness != 0f) effects.add(Brightness(a.brightness.coerceIn(-1f, 1f)))
        if (a.contrast != 0f) effects.add(Contrast(a.contrast.coerceIn(-1f, 1f)))
        if (a.blur > 0f) effects.add(GaussianBlur(a.blur.coerceIn(.1f, 15f)))
        if (a.mosaic > 0f) effects.add(MosaicEffect(a.mosaic))
        if(lutFile!=null&&a.lutIntensity>0f)effects.add(CubeLutEffect(lutFile,a.lutIntensity))
        a.mosaicRegions.take(8).filter { it.end > clip.start && it.start < clip.end && it.strength > 0f }.forEach { effects.add(MosaicEffect(it.strength,it,clip.start,clip.speed,clip.timeMap)) }
        // The same ordered stack is used in CompositionPlayer and Transformer.
        for (entry in a.videoEffects) {
            if (entry.kind !in AndroidVideoEffects.ids || entry.sourceEnd <= clip.start || entry.sourceStart >= clip.end) continue
            if (entry.kind in AndroidVideoEffects.analogIds) effects.add(AnalogVideoEffect(entry, clip.start, clip.speed,clip.timeMap))
            else effects.add(CatalogVideoEffect(entry, clip.start, clip.speed,clip.timeMap))
            if (entry.kind == "camcorder_vhs" || entry.kind == "viewfinder") {
                effects.add(OverlayEffect(listOf(CamcorderHudOverlay(entry, clip.start, clip.speed,clip.timeMap))))
            }
        }
        if (a.stabilization!=null || a.mirror || a.pose != ClipPose() || a.keys.isNotEmpty() || a.animationIn != "none" || a.animationOut != "none" || a.animationLoop != "none") {
            val motion = a.motionEvaluator()
            effects.add(MatrixTransformation { us ->
                val seconds = (us / 1_000_000.0).coerceIn(0.0, clip.duration)
                val p = motion.poseAt(clip.timeMap.sourceAt(seconds))
                val animation = ClipAnimationCatalog.sample(a.animationIn,a.animationOut,a.animationLoop,a.animationSeconds,clip.duration,seconds)
                val stab=a.stabilization
                val correction=stab?.offset(clip.timeMap.sourceAt(seconds))?: (0f to 0f)
                val zoom = p.scale.coerceIn(.1f,10f)*(if(stab==null)1f else 1f+(stab.zoom-1f)*stab.strength)
                val ax = 2*p.anchorX.coerceIn(0f,1f)-1
                val ay = 1-2*p.anchorY.coerceIn(0f,1f)
                Matrix().apply {
                    setTranslate(-ax,-ay)
                    postScale(zoom * p.scaleX.coerceIn(.25f,4f) * animation.scaleX * (if (a.mirror) -1f else 1f),
                        zoom * p.scaleY.coerceIn(.25f,4f) * animation.scaleY)
                    postRotate(p.rotation + animation.rotation)
                    postTranslate(ax + p.x + animation.x+correction.first, ay + p.y + animation.y+correction.second)
                }
            })
        }
        val hasOpacity=a.pose.opacity!=1f||a.keys.any{ClipMotionChannel.OPACITY in it.channels&&it.pose.opacity!=1f}
        val opacityMotion=if(hasOpacity)a.motionEvaluator()else null
        if (!mute&&(ClipAnimationCatalog.usesGain(a.animationIn) || ClipAnimationCatalog.usesGain(a.animationOut) || a.transition == "black" || hasOpacity)) {
            effects.add(RgbMatrix { us, _ ->
                val t = us / 1_000_000.0
                var gain = ClipAnimationCatalog.sample(a.animationIn,a.animationOut,a.animationLoop,a.animationSeconds,clip.duration,t.coerceIn(0.0,clip.duration)).gain
                if(!mute&&opacityMotion!=null)gain*=opacityMotion.poseAt(clip.timeMap.sourceAt(t)).opacity.coerceIn(0f,1f)
                if (a.transition == "black") gain *= ((clip.duration - t) / a.transitionSeconds.coerceAtLeast(.001)).toFloat().coerceIn(0f, 1f)
                floatArrayOf(gain,0f,0f,0f, 0f,gain,0f,0f, 0f,0f,gain,0f, 0f,0f,0f,1f)
            })
        }
        if (a.mask != "none") effects.add(if(mute)PipMaskEffect(a.mask)else OverlayEffect(listOf(ShapeMask(a.mask))))
        a.personCutout?.let{effects.add(PersonCutoutEffect(it))}
        a.chroma?.let{effects.add(ChromaKeyEffect(it))}
        if(hideVideo)effects.add(RgbMatrix{_,_->floatArrayOf(0f,0f,0f,0f,0f,0f,0f,0f,0f,0f,0f,0f,0f,0f,0f,1f)})
        outputSize?.let {
            if(backdrop!=null&&!hideVideo)effects.add(CanvasBackdropEffect(backdrop,it,fill,backdropFile))
            else effects.add(Presentation.createForWidthAndHeight(it.width,it.height,
                if(fill)Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP else Presentation.LAYOUT_SCALE_TO_FIT))
        }
        if(!hideVideo&&transitionWindows.isNotEmpty())effects.add(BoundaryTransitionEffect(transitionWindows))
        // 정지 사진은 물리 원본 시간이 없다. 잘린 사진을 실제 표시 소스 길이만큼
        // 생성해 전환용 앞/뒤 조각과 PIP의 메인 시간축을 일치시킨다.
        val stillDurationMs=((clip.end-clip.start)*1000).roundToLong().coerceAtLeast(1)
        val item=if(clip.isImage)MediaItem.Builder().setUri(Uri.fromFile(file)).setImageDurationMs(stillDurationMs).build()
            else media(file,clip.start,clip.end)
        return EditedMediaItem.Builder(item).setDurationUs(if(clip.isImage)stillDurationMs*1000 else clip.sourceDuration.us())
            .apply { if (clip.isImage) setFrameRate(30) }
            .setRemoveAudio(mute).setSpeed(clipSpeedProvider(clip)).setEffects(Effects(if (!mute && (hideOriginal || clip.originalAudioDetached || a.volume != 1f || a.fadeIn > 0 || a.fadeOut > 0 || a.originalGainKeys.isNotEmpty() || a.noiseThreshold>0f || a.pitchSemitones!=0f))
                if(hideOriginal)listOf(VolumeEnvelope(0f,0.0,0.0,clip.duration))else originalAudioEffects(clip) else emptyList(), effects)).build()
    }
}

/** 원본을 변경하지 않는 PCM16 볼륨과 페이드. */
@UnstableApi
private fun audioEffects(semitones:Float,envelope:VolumeEnvelope):List<AudioProcessor> = buildList {
    if(semitones.isFinite()&&semitones!=0f)add(SonicAudioProcessor().apply{setSpeed(1f);setPitch(Math.pow(2.0,semitones.coerceIn(-12f,12f)/12.0).toFloat())})
    add(envelope)
}

private fun originalAudioEffects(clip:EditClip):List<AudioProcessor> = audioEffects(if(clip.originalAudioDetached)0f else clip.appearance.pitchSemitones,originalVolumeEnvelope(clip))

private fun originalVolumeEnvelope(clip:EditClip):VolumeEnvelope {
    val a=clip.appearance
    return VolumeEnvelope(if(clip.originalAudioDetached)0f else a.volume,a.fadeIn,a.fadeOut,clip.duration,
        if(!clip.originalAudioDetached&&a.originalGainKeys.isNotEmpty())AudioGainEvaluator(a.volume,a.originalGainKeys)else null,
        sourceTime={t->clip.timeMap.sourceAt(t)},noiseThreshold=a.noiseThreshold)
}

@UnstableApi
private class VolumeEnvelope(private val volume: Float, private val fadeIn: Double, private val fadeOut: Double,
                             private val duration: Double, private val gainKeys: AudioGainEvaluator? = null,
                             private val sourceStart: Double = 0.0, private val sourceSpeed:Double = 1.0,
                             private val sourceTime:((Double)->Double)?=null,private val noiseThreshold:Float=0f,
                             private val duck:VoiceDucking?=null,private val duckStart:Double=0.0) : BaseAudioProcessor() {
    private var frames = 0L
    private var envelope=0.0
    private var gate=1.0
    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT) throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        return inputAudioFormat
    }
    override fun onFlush(streamMetadata: AudioProcessor.StreamMetadata) {
        envelope=0.0;gate=1.0
        frames = (streamMetadata.positionOffsetUs * inputAudioFormat.sampleRate / 1_000_000).coerceAtLeast(0)
    }
    override fun queueInput(inputBuffer: ByteBuffer) {
        val output = replaceOutputBuffer(inputBuffer.remaining()).order(ByteOrder.nativeOrder())
        inputBuffer.order(ByteOrder.nativeOrder())
        val channels = inputAudioFormat.channelCount
        val sampleRate = inputAudioFormat.sampleRate
        val fixedGain = volume.coerceIn(0f, 2f).toDouble()
        // The common fixed-volume path needs neither time mapping nor exponentials.
        if (fadeIn <= 0 && fadeOut <= 0 && gainKeys == null && noiseThreshold <= 0f && duck==null) {
            val frameCount = inputBuffer.remaining() / (channels * 2)
            val samples = frameCount * channels
            repeat(samples) {
                val value = inputBuffer.short
                output.putShort(if (fixedGain == 1.0) value else
                    (value * fixedGain).roundToInt().coerceIn(-32768, 32767).toShort())
            }
            frames += frameCount
            output.flip()
            return
        }
        // These coefficients depend only on sample rate, never on sample values.
        val rate = sampleRate.coerceAtLeast(1)
        val attack = 1-kotlin.math.exp(-1.0/(rate*.004))
        val release = 1-kotlin.math.exp(-1.0/(rate*.065))
        val gateAttack = 1-kotlin.math.exp(-1.0/(rate*.008))
        val gateRelease = 1-kotlin.math.exp(-1.0/(rate*.09))
        val threshold = noiseThreshold.coerceAtLeast(.0001f)
        while (inputBuffer.remaining() >= channels * 2) {
            val t = frames.toDouble() / sampleRate
            val incoming = if (fadeIn > 0) (t / fadeIn).coerceIn(0.0, 1.0) else 1.0
            val outgoing = if (fadeOut > 0) ((duration - t) / fadeOut).coerceIn(0.0, 1.0) else 1.0
            val gain = (gainKeys?.gainAt(sourceTime?.invoke(t)?:sourceStart+t*sourceSpeed)?.toDouble() ?: fixedGain) * minOf(incoming, outgoing) * (duck?.gainAt(duckStart+t)?:1.0)
            if(noiseThreshold>0f){
                var peak=0.0;val offset=inputBuffer.position()
                for(ch in 0 until channels)peak=maxOf(peak,kotlin.math.abs(inputBuffer.getShort(offset+ch*2).toDouble())/32768)
                envelope+=(peak-envelope)*(if(peak>envelope)attack else release)
                val target=(envelope/threshold).coerceIn(.08,1.0)
                gate+=(target-gate)*(if(target>gate)gateAttack else gateRelease)
            }
            repeat(channels) { output.putShort((inputBuffer.short * gain * gate).roundToInt().coerceIn(-32768, 32767).toShort()) }
            frames++
        }
        output.flip()
    }
}

@UnstableApi
private class ShapeMask(private val shape: String) : CanvasOverlay(true) {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.BLACK }
    override fun onDraw(canvas: Canvas, presentationTimeUs: Long) {
        canvas.drawColor(Color.TRANSPARENT, android.graphics.PorterDuff.Mode.CLEAR)
        val w = canvas.width.toFloat(); val h = canvas.height.toFloat()
        val path = Path().apply {
            fillType = Path.FillType.EVEN_ODD
            addRect(0f, 0f, w, h, Path.Direction.CW)
            if (shape == "circle") addCircle(w / 2, h / 2, minOf(w,h) * .45f, Path.Direction.CW)
            else addRect(w*.08f,h*.2f,w*.92f,h*.8f,Path.Direction.CW)
        }
        canvas.drawPath(path, paint)
    }
}
