package com.jongseowon.frameeditor

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.PlayerView
import com.jongseowon.frameeditor.model.*
import com.jongseowon.frameeditor.data.ProjectRepository
import kotlinx.coroutines.delay

/** PIP 속성 초안과 실제 프로젝트 합성 프레임. 확정 한 번만 프로젝트 이력에 기록한다. */
@OptIn(UnstableApi::class)
@Composable
internal fun PipDetailWorkspace(project:EditProject,layer:VideoLayer,entry:AndroidToolbarTool,repository:ProjectRepository,
                                time:Double,onClose:()->Unit,onError:(String)->Unit,onApply:(EditProject)->Boolean){
    var draft by remember(layer.id){mutableStateOf(layer)}
    var renderedDraft by remember(layer.id){mutableStateOf(layer)}
    var view by remember{mutableStateOf<PlayerView?>(null)}
    var ready by remember{mutableStateOf(false)}
    var playing by remember{mutableStateOf(false)}
    fun rangeStart(v:VideoLayer)=v.start.coerceIn(0.0,project.duration)
    val isAnimation = entry == AndroidToolbarTool.ANIMATION
    fun rangeEnd(v: VideoLayer) =
        if (isAnimation) project.duration else minOf(v.end, project.duration).coerceAtLeast(rangeStart(v))
    var cursor by remember(layer.id){mutableDoubleStateOf(time.coerceIn(rangeStart(layer),rangeEnd(layer)))}
    var anchor by remember(layer.id){mutableDoubleStateOf(cursor)}
    var revision by remember{mutableIntStateOf(0)}
    var resume by remember{mutableStateOf(false)}
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) {
                resume = false
                view?.player?.pause()
                playing = false
            }
        }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    var photoDialog by remember{mutableStateOf(false)}
    var autoKey by remember(layer.id){mutableStateOf(true)}
    var motionChannel by remember(layer.id){mutableStateOf(ClipMotionChannel.X)}
    val maxDuration=(project.duration-draft.start).coerceAtLeast(.1)
    val valid=draft.clip.duration>=.05&&draft.end<=project.duration+.001&&!project.trackState(layer.id).locked&&!project.trackState(layer.id).hidden
    val next=remember(project,draft){project.copy(videoLayers=project.videoLayers.map{if(it.id==layer.id)draft else it})}
    val review=remember(project,renderedDraft){project.copy(videoLayers=project.videoLayers.map{if(it.id==layer.id)renderedDraft else it})}
    fun rebuild(t:Double,play:Boolean=false){view?.player?.pause();ready=false;playing=false;anchor=t;cursor=t;resume=play;revision++}
    LaunchedEffect(draft){
        if(draft!=renderedDraft){
            resume = false
            view?.player?.pause();playing=false
            delay(180)
            renderedDraft=draft
            rebuild(cursor.coerceIn(rangeStart(draft),rangeEnd(draft)))
        }
    }
    LaunchedEffect(view,ready){
        val player=view?.player?:return@LaunchedEffect
        while(true){
            if(ready){
                playing=player.playWhenReady&&player.playbackState!=Player.STATE_ENDED
                if(player.isPlaying)cursor=player.currentPosition/1000.0
                if(player.playbackState==Player.STATE_ENDED||cursor>=rangeEnd(renderedDraft)){
                    player.pause();playing=false;cursor=rangeEnd(renderedDraft)
                }
            }
            delay(40)
        }
    }
    val preview:@Composable (Modifier)->Unit={modifier->
        Column(modifier){
            val requestRevision = revision
            key(requestRevision){
                ArtworkFrame(review,repository,anchor,Modifier.weight(1f).fillMaxWidth().testTag("pip-draft-preview"),{v,r->
                    if (requestRevision == revision) {
                        view = v
                        ready = r
                        if (r && resume) {
                            resume = false
                            if (lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) {
                                v?.player?.play()
                                playing = true
                            }
                        }
                    }
                },onError)
            }
            EditorModeTransport(cursor.toFloat(),project.duration,playing,{fraction->
                val t=(fraction*project.duration).coerceIn(rangeStart(renderedDraft),rangeEnd(renderedDraft))
                resume=false;view?.player?.pause();playing=false;cursor=t
                if(ready&&view?.player?.playbackState!=Player.STATE_ENDED)view?.player?.seekTo(PreviewSeekPolicy.framePosition(t,project.duration))else rebuild(t)
            },{
                val player=view?.player
                if(ready&&player!=null){
                    if(playing){player.pause();playing=false}
                    else if(cursor>=rangeEnd(renderedDraft)-.02||player.playbackState==Player.STATE_ENDED)rebuild(rangeStart(renderedDraft),true)
                    else{player.play();playing=true}
                }
                else if (resume) resume = false
            },ready || resume)
        }
    }
    val a=draft.clip.appearance
    val placement=if(draft.layout==null)draft.placementAppearance().poseAt(draft.placementSource(cursor))else ClipPose(x=draft.x,y=draft.y,scale=draft.scale,opacity=draft.opacity)
    fun setPlacement(channel:ClipMotionChannel,value:Float){draft=draft.setPlacementValue(cursor,channel,value)}
    fun update(value:ClipAppearance){draft=draft.copy(clip=draft.clip.copy(appearance=value))}
    fun previewAnimation(appearance: ClipAppearance, exit: Boolean) {
        val updated = draft.copy(clip = draft.clip.copy(appearance = appearance))
        val start = if (exit) {
            (updated.end - appearance.animationSeconds).coerceIn(rangeStart(updated), project.duration)
        } else rangeStart(updated)
        val player = view?.player
        draft = updated
        if (updated == renderedDraft && ready && player != null && player.playbackState != Player.STATE_ENDED) {
            cursor = start
            player.seekTo(PreviewSeekPolicy.framePosition(start, project.duration))
            player.play()
            playing = true
        } else {
            renderedDraft = updated
            rebuild(start, play = true)
        }
    }
    val title=if(entry==AndroidToolbarTool.ADJUST)R.string.tool_order_pip else entry.titleRes
    CompositionLocalProvider(LocalInlineEditorMode provides InlineEditorMode(EditorModePlacement.SHARED_PREVIEW,"pip-detail",preview)){
        AndroidEditorWorkspace(onDismissRequest=onClose,title={Text(stringResource(title))},text={
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(6.dp)){
                TextButton(onClick={
                    when(entry){
                        AndroidToolbarTool.SPEED->draft=draft.copy(clip=draft.clip.copy(speed=1.0,speedCurve=null))
                        AndroidToolbarTool.VIDEO_ROTATE->update(a.copy(mirror=false,pose=a.pose.copy(rotation=0f)))
                        AndroidToolbarTool.VIDEO_CROP->update(a.copy(crop=ClipCrop()))
                        AndroidToolbarTool.VIDEO_SCALE->{setPlacement(ClipMotionChannel.SCALE,.35f);update(a.copy(pose=a.pose.copy(scale=1f,scaleX=1f,scaleY=1f)))}
                        AndroidToolbarTool.VIDEO_POSITION->{setPlacement(ClipMotionChannel.X,.5f);setPlacement(ClipMotionChannel.Y,.5f)}
                        AndroidToolbarTool.VOLUME->draft=draft.copy(sourceAudioEnabled=false,clip=draft.clip.copy(appearance=a.copy(volume=0f)))
                        AndroidToolbarTool.VIDEO_OPACITY->setPlacement(ClipMotionChannel.OPACITY,1f)
                        AndroidToolbarTool.ANIMATION->update(a.copy(animationIn="none",animationOut="none",animationLoop="none",animationSeconds=.5))
                        AndroidToolbarTool.MASK->update(a.copy(mask="none"))
                        AndroidToolbarTool.KEYFRAMES->draft=draft.copy(placementKeys=emptyList())
                        AndroidToolbarTool.PHOTO_DURATION->draft.clip.resizedPhoto(minOf(3.0,maxDuration))?.let{draft=draft.copy(clip=it)}
                        else->draft=layer
                    }
                }){Text(stringResource(R.string.android_shared_ui_034))}
                when(entry){
                    AndroidToolbarTool.KEYFRAMES->{
                        val keyTime=draft.placementKeyAt(cursor)?.sourceTime?:draft.placementSource(cursor)
                        val motion=draft.placementAppearance()
                        Row(verticalAlignment=Alignment.CenterVertically){Text(stringResource(R.string.frame_auto_key),Modifier.weight(1f));Switch(autoKey,{autoKey=it},enabled=!playing)}
                        pipPlacementChannels.forEach{channel->
                            val has=motion.channelKeys(channel).any{kotlin.math.abs(it.sourceTime-keyTime)<=.001}
                            val range=when(channel){ClipMotionChannel.X,ClipMotionChannel.Y->-1f..2f;ClipMotionChannel.SCALE->.1f..3f;else->0f..1f}
                            val value=channel.get(motion.poseAt(keyTime))
                            Row(verticalAlignment=Alignment.CenterVertically){
                                IconButton(enabled=!playing&&valid,onClick={motionChannel=channel;draft=draft.togglePlacementChannel(cursor,channel)}){FrameKeyframeIcon(has,stringResource(if(has)R.string.parity_key_remove else R.string.parity_key_add),MaterialTheme.colorScheme.primary,Modifier.size(22.dp))}
                                Text(stringResource(motionLabel(channel)),Modifier.weight(1f))
                                Text(String.format(java.util.Locale.getDefault(),"%.0f%%",value*100))
                            }
                            Slider(value=value.coerceIn(range),onValueChange={motionChannel=channel;draft=draft.editPlacementKey(cursor,channel,it,autoKey)},valueRange=range,enabled=!playing&&valid&&(autoKey||has))
                        }
                        HorizontalDivider()
                        Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(4.dp)){pipPlacementChannels.forEach{channel->FilterChip(selected=motionChannel==channel,onClick={motionChannel=channel},label={Text(stringResource(motionLabel(channel)),maxLines=1)})}}
                        KeyframeCurveControls(motion.channelCurve(keyTime,motionChannel),keyTime.toFloat()){curve->draft=draft.copy(placementKeys=motion.withChannelCurve(keyTime,motionChannel,curve).keys)}
                        motion.channelKeys(motionChannel).filter{it.sourceTime in draft.clip.start..draft.clip.end}.forEach{key->
                            TextButton(enabled=!playing,onClick={rebuild(draft.start+draft.clip.timeMap.localAt(key.sourceTime))}){Text(String.format(java.util.Locale.getDefault(),"%.3f",draft.start+draft.clip.timeMap.localAt(key.sourceTime)))}
                        }
                    }
                    AndroidToolbarTool.PHOTO_DURATION->{
                        TextButton(onClick={photoDialog=true}){Text(stringResource(R.string.l10n_duration)+" · "+String.format(java.util.Locale.getDefault(),"%.3f",draft.clip.duration))}
                        if(photoDialog)PhotoDurationDialog(draft.clip.duration,minOf(3600.0,maxDuration),{photoDialog=false}){seconds->
                            val resized=draft.clip.resizedPhoto(seconds)
                            if(resized==null)false else{draft=draft.copy(clip=resized);photoDialog=false;true}
                        }
                    }
                    AndroidToolbarTool.SPEED->RangeControl(stringResource(R.string.tool_order_speed),draft.clip.speed.toFloat(),.25f..10f,resetValue=1f){
                        val c=draft.clip.copy(speed=it.toDouble(),speedCurve=null)
                        draft=draft.copy(clip=c)
                    }
                    AndroidToolbarTool.VIDEO_ROTATE->{
                        Row(horizontalArrangement=Arrangement.spacedBy(6.dp)){
                            OutlinedButton(onClick={update(a.copy(pose=a.pose.copy(rotation=(a.pose.rotation-90)%360)))}){Text("−90°")}
                            OutlinedButton(onClick={update(a.copy(pose=a.pose.copy(rotation=(a.pose.rotation+90)%360)))}){Text("+90°")}
                            FilterChip(a.mirror,{update(a.copy(mirror=!a.mirror))},{Text("↔")})
                        }
                        RangeControl(stringResource(R.string.frame_video_rotate),a.pose.rotation,-360f..360f,resetValue=0f){update(a.copy(pose=a.pose.copy(rotation=it)))}
                    }
                    AndroidToolbarTool.VIDEO_CROP->{
                        val c=a.crop.normalized()
                        RangeControl(stringResource(R.string.frame_crop_left),c.left,0f..(c.right-.05f).coerceAtLeast(.001f),percent=true){update(a.copy(crop=c.copy(left=it).normalized()))}
                        RangeControl(stringResource(R.string.frame_crop_top),c.top,0f..(c.bottom-.05f).coerceAtLeast(.001f),percent=true){update(a.copy(crop=c.copy(top=it).normalized()))}
                        RangeControl(stringResource(R.string.frame_crop_right),c.right,(c.left+.05f).coerceAtMost(.999f)..1f,percent=true){update(a.copy(crop=c.copy(right=it).normalized()))}
                        RangeControl(stringResource(R.string.frame_crop_bottom),c.bottom,(c.top+.05f).coerceAtMost(.999f)..1f,percent=true){update(a.copy(crop=c.copy(bottom=it).normalized()))}
                    }
                    AndroidToolbarTool.VIDEO_SCALE->{
                        RangeControl(stringResource(R.string.l10n_size),placement.scale,.1f..3f,percent=true,resetValue=.35f){setPlacement(ClipMotionChannel.SCALE,it)}
                        RangeControl("X",a.pose.scaleX,.25f..4f,percent=true,resetValue=1f){update(a.copy(pose=a.pose.copy(scaleX=it)))}
                        RangeControl("Y",a.pose.scaleY,.25f..4f,percent=true,resetValue=1f){update(a.copy(pose=a.pose.copy(scaleY=it)))}
                    }
                    AndroidToolbarTool.VIDEO_POSITION->{
                        RangeControl("X",placement.x-.5f,-1.5f..1.5f,percent=true,resetValue=0f){setPlacement(ClipMotionChannel.X,it+.5f)}
                        RangeControl("Y",placement.y-.5f,-1.5f..1.5f,percent=true,resetValue=0f){setPlacement(ClipMotionChannel.Y,it+.5f)}
                        TextButton(onClick={setPlacement(ClipMotionChannel.X,.5f);setPlacement(ClipMotionChannel.Y,.5f)}){Text(stringResource(R.string.android_shared_ui_048))}
                    }
                    AndroidToolbarTool.VOLUME->{
                        RangeControl(stringResource(R.string.tool_order_volume),if(draft.sourceAudioEnabled)a.volume else 0f,0f..2f,percent=true,resetValue=0f){
                            draft=draft.copy(sourceAudioEnabled=it>0f,clip=draft.clip.copy(appearance=a.copy(volume=it)))
                        }
                    }
                    AndroidToolbarTool.VIDEO_OPACITY->RangeControl(stringResource(R.string.l10n_opacity),placement.opacity,0f..1f,percent=true,resetValue=1f){setPlacement(ClipMotionChannel.OPACITY,it)}
                    AndroidToolbarTool.ANIMATION->{
                        ChoiceRow(ClipAnimationCatalog.starts,a.animationIn){previewAnimation(a.copy(animationIn=it), exit = false)}
                        ChoiceRow(ClipAnimationCatalog.ends,a.animationOut){previewAnimation(a.copy(animationOut=it), exit = true)}
                        ChoiceRow(ClipAnimationCatalog.loops,a.animationLoop){previewAnimation(a.copy(animationLoop=it), exit = false)}
                        RangeControl(stringResource(R.string.l10n_duration),a.animationSeconds.toFloat(),.1f..3f,resetValue=.5f){update(a.copy(animationSeconds=it.toDouble()))}
                    }
                    AndroidToolbarTool.MASK->ChoiceRow(listOf("none" to stringResource(R.string.l10n_none),"circle" to stringResource(R.string.l10n_circle),"rectangle" to stringResource(R.string.l10n_rectangle)),a.mask){update(a.copy(mask=it))}
                    else->{
                        RangeControl(stringResource(R.string.l10n_start_time),draft.start.toFloat(),0f..maxOf(.001f,(project.duration-draft.clip.duration).toFloat()),resetValue=0f){draft=draft.copy(start=it.toDouble())}
                        ChromaControls(a.chroma,repository.mediaFile(project,draft.clip),draft.clip.timeMap.sourceAt((cursor-draft.start).coerceIn(0.0,draft.clip.duration)),draft.clip.isImage){update(a.copy(chroma=it))}
                        PersonCutoutControls(a.personCutout){update(a.copy(personCutout=it))}
                        Text(stringResource(R.string.parity_ui_filter))
                        AndroidFilterGrid(a.filter){update(a.copy(filter=it,lutFile=null))}
                    }
                }
                if(!valid)Text(stringResource(R.string.frame_audio_range_error),color=MaterialTheme.colorScheme.error)
            }
        },confirmButton={TextButton(enabled=valid,onClick={onApply(next)}){Text(stringResource(R.string.parity_apply))}},
            dismissButton={TextButton(onClick=onClose){Text(stringResource(R.string.parity_close))}})
    }
}
