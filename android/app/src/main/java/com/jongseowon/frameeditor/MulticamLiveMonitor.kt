package com.jongseowon.frameeditor

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.Player
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.PlayerView
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.media.*
import com.jongseowon.frameeditor.model.*
import kotlinx.coroutines.delay
import kotlinx.coroutines.CancellationException

@OptIn(UnstableApi::class)
@Composable
internal fun MulticamLiveMonitor(project:EditProject,plan:MulticamGroup,repository:ProjectRepository,
                                cursor:Double,onCursor:(Double)->Unit,onSwitch:(Double,String)->Unit,onClose:()->Unit){
    val context=LocalContext.current
    val monitor=remember(project.id,project.proxySources,plan.angles,plan.masterAngleId){plan.monitorProject(project)}
    if(monitor==null){Text(stringResource(R.string.frame_multicam_monitor_limit));TextButton(onClick=onClose){Text(stringResource(R.string.parity_close))};return}
    val player=remember(monitor){createPreviewPlayer(context,true)}
    var ready by remember(player){mutableStateOf(false)}
    var playing by remember(player){mutableStateOf(false)}
    var ended by remember(player){mutableStateOf(false)}
    var failure by remember(player){mutableStateOf<String?>(null)}
    var position by remember(player){mutableDoubleStateOf(cursor.coerceIn(0.0,plan.duration))}
    val latestCursor=rememberUpdatedState(onCursor)
    val latestSwitch=rememberUpdatedState(onSwitch)
    DisposableEffect(player){
        val listener=object:Player.Listener{
            override fun onPlaybackStateChanged(state:Int){ready=state==Player.STATE_READY;ended=state==Player.STATE_ENDED}
            override fun onIsPlayingChanged(isPlaying:Boolean){playing=isPlaying}
            override fun onPlayerError(error:PlaybackException){failure=error.message;playing=false}
        }
        player.addListener(listener)
        onDispose{player.removeListener(listener);player.release()}
    }
    LaunchedEffect(player){
        try{
            player.setComposition(ProjectComposition.build(monitor,repository,preview=true),(position*1000).toLong())
            player.prepare()
            while(true){
                delay(40)
                if(playing){position=(player.currentPosition/1000.0).coerceIn(0.0,plan.duration);latestCursor.value(position)}
                if(ended){position=plan.duration;latestCursor.value(position)}
            }
        }catch(e:CancellationException){throw e}catch(e:Exception){failure=e.message?:context.getString(R.string.parity_ui_preview_error)}
    }
    val cut=plan.cuts.lastOrNull{it.time<=position}?:plan.cuts.first()
    Column(Modifier.fillMaxWidth(),verticalArrangement=Arrangement.spacedBy(6.dp)){
        Text(stringResource(R.string.frame_multicam_monitor_audio),style=MaterialTheme.typography.bodySmall)
        if(failure!=null)Text(failure?:stringResource(R.string.parity_ui_preview_error),color=MaterialTheme.colorScheme.error)
        else{
            AndroidView(factory={PlayerView(it).apply{this.player=player;useController=false}},modifier=Modifier.fillMaxWidth().aspectRatio(16f/9f),
                onRelease={it.player=null},update={if(it.player!==player)it.player=player})
            if(!ready&&!ended)LinearProgressIndicator(Modifier.fillMaxWidth())
            Slider(position.toFloat().coerceIn(0f,plan.duration.toFloat()),{v->
                player.pause();position=v.toDouble();player.seekTo((position*1000).toLong());latestCursor.value(position)
            },valueRange=0f..plan.duration.toFloat(),enabled=ready||ended)
            Row(horizontalArrangement=Arrangement.spacedBy(6.dp)){
                TextButton(enabled=ready||ended,onClick={
                    if(playing)player.pause()else{
                        if(ended){position=0.0;player.seekTo(0L)}
                        player.play()
                    }
                }){Text(stringResource(if(playing)R.string.parity_stop else R.string.parity_preview))}
                TextButton(onClick=onClose){Text(stringResource(R.string.parity_close))}
            }
            plan.angles.chunked(2).forEach{row->Row(horizontalArrangement=Arrangement.spacedBy(6.dp)){
                row.forEach{angle->
                    FilterChip(cut.angleId==angle.clip.id,onClick={
                        val time=(player.currentPosition/1000.0).coerceIn(0.0,plan.duration-.05)
                        latestSwitch.value(time,angle.clip.id)
                    },label={Text(stringResource(R.string.advanced_camera_number,plan.angles.indexOf(angle)+1))},enabled=ready)
                }
            }}
        }
    }
}
