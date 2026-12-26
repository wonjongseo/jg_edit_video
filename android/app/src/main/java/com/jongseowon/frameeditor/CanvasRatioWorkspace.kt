package com.jongseowon.frameeditor

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.Player
import androidx.media3.ui.PlayerView
import com.jongseowon.frameeditor.model.*
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import com.jongseowon.frameeditor.model.ProjectCanvasRatios
import com.jongseowon.frameeditor.model.PreviewSeekPolicy
import com.jongseowon.frameeditor.data.ProjectRepository
import kotlinx.coroutines.delay

@OptIn(UnstableApi::class)
@Composable
internal fun CanvasRatioWorkspace(project:EditProject,repository:ProjectRepository,time:Double,
                                  onClose:()->Unit,onError:(String)->Unit,onApply:(EditProject)->Boolean){
    val context=LocalContext.current
    val scope=rememberCoroutineScope()
    val initialClip=remember(project.id){MainClipIndex(project.clips).locate(time)?.clip ?: project.clips.first()}
    var backdrop by remember(project.id){mutableStateOf(initialClip.appearance.backdrop)}
    var applyAll by remember(project.id){mutableStateOf(false)}
    val imported=remember(project.id){mutableListOf<File>()}
    val kept=remember(project.id){mutableSetOf<String>()}
    var importing by remember{mutableStateOf(false)}
    DisposableEffect(project.id){onDispose{imported.filterNot{it.name in kept}.forEach{it.delete()}}}
    var ratio by remember(project.id){mutableStateOf(project.canvasRatio)}
    var custom by remember(project.id){mutableStateOf(false)}
    var width by remember(project.id){mutableStateOf("16")}
    var height by remember(project.id){mutableStateOf("9")}
    var safeArea by remember(project.id){mutableStateOf(false)}
    var anchor by remember(project.id){mutableDoubleStateOf(time.coerceIn(0.0,project.duration))}
    var cursor by remember(project.id){mutableDoubleStateOf(anchor)}
    var view by remember{mutableStateOf<PlayerView?>(null)}
    var ready by remember{mutableStateOf(false)}
    var playing by remember{mutableStateOf(false)}
    var revision by remember{mutableIntStateOf(0)}
    var resumeOnFrame by remember{mutableStateOf(false)}
    val draft=remember(project,ratio,backdrop,applyAll){
        project.copy(canvasRatio=ratio,clips=project.clips.map{clip->
            if((applyAll||clip.id==initialClip.id)&&clip.appearance.backdrop!=backdrop)clip.copy(appearance=clip.appearance.copy(backdrop=backdrop))
            else clip
        })
    }
    val preview=remember(draft){draft.copy(exportOptions=draft.exportOptions.copy(colorMode="sdr"))}
    fun rebuildAt(value:Double,resume:Boolean=false){
        view?.player?.pause()
        anchor=value;cursor=value;playing=false;ready=false;resumeOnFrame=resume
        revision++
    }
    fun choose(value:String){
        if(value==ratio)return
        rebuildAt(cursor);ratio=value
    }
    fun chooseBackdrop(value:CanvasBackdrop?){
        val next=value?.normalized()
        if(next==backdrop)return
        rebuildAt(cursor);backdrop=next
    }
    val imagePicker=rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()){uri->
        if(uri!=null&&!importing){
            importing=true
            scope.launch{
                var file:File?=null
                var accepted=false
                try{
                    withContext(Dispatchers.IO){
                        val importedFile=repository.importAsset(context,project,uri)
                        file=importedFile
                        val opts=android.graphics.BitmapFactory.Options().apply{inJustDecodeBounds=true}
                        android.graphics.BitmapFactory.decodeFile(importedFile.absolutePath,opts)
                        require(opts.outWidth in 1..32768&&opts.outHeight in 1..32768&&opts.outMimeType!="image/gif")
                    }
                    val readyFile=requireNotNull(file);imported.add(readyFile)
                    chooseBackdrop(CanvasBackdrop("image",imageFile=readyFile.name));accepted=true
                }catch(e:CancellationException){throw e}
                catch(e:Exception){onError(editorFailure(context,e,R.string.l10n_image_invalid))}
                finally{if(!accepted)file?.delete();importing=false}
            }
        }
    }
    LaunchedEffect(view,ready){
        val player=view?.player?:return@LaunchedEffect
        while(true){
            if(ready){
                playing=player.playWhenReady&&player.playbackState!=Player.STATE_ENDED
                // 정지/탐색 요청 위치를 이전 프레임 콜백으로 덮어쓰지 않는다.
                if(player.playbackState==Player.STATE_ENDED)cursor=project.duration
                else if(player.isPlaying)cursor=(player.currentPosition/1000.0).coerceIn(0.0,project.duration)
            }
            delay(40)
        }
    }
    val video:@Composable (Modifier)->Unit={modifier->
        Column(modifier){
            key(ratio,backdrop,applyAll,anchor,revision){
                ArtworkFrame(preview,repository,anchor,Modifier.weight(1f).fillMaxWidth().testTag("canvas-ratio-preview"),{v,rendered->
                    view=v;ready=rendered
                    if(rendered&&v?.player!=null&&resumeOnFrame){
                        resumeOnFrame=false;v.player?.play();playing=true
                    }
                },onError){_->
                    Box(Modifier.fillMaxSize().then(if(ready)Modifier.testTag("canvas-ratio-rendered-frame")else Modifier),contentAlignment=Alignment.Center){
                        if(safeArea)Box(Modifier.fillMaxSize(.9f).border(1.dp,MaterialTheme.colorScheme.primary))
                    }
                }
            }
            EditorModeTransport(cursor.toFloat(),project.duration,playing,{fraction->
                val player=view?.player
                player?.pause();cursor=(fraction*project.duration).coerceIn(0.0,project.duration);playing=false
                if(player!=null&&ready&&player.playbackState!=Player.STATE_ENDED)player.seekTo(PreviewSeekPolicy.framePosition(cursor,project.duration))
                else rebuildAt(cursor)
            },{
                val player=view?.player
                if(ready&&player!=null){
                    if(player.playWhenReady&&player.playbackState!=Player.STATE_ENDED){player.pause();playing=false}else{
                        if(PreviewSeekPolicy.shouldRestart(cursor,project.duration,player.playbackState==Player.STATE_ENDED))rebuildAt(0.0,true)
                        else{player.play();playing=true}
                    }
                }
            },enabled=ready)
        }
    }
    // Keep the existing editor window; the preview is the draft composition, not a crop of a stale surface.
    CompositionLocalProvider(LocalInlineEditorMode provides InlineEditorMode(EditorModePlacement.SHARED_PREVIEW,"canvas",video)){
        AndroidEditorWorkspace(onDismissRequest=onClose,title={Text(stringResource(R.string.parity_canvas))},text={
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(6.dp)){
                Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                    Text(stringResource(R.string.frame_canvas_project_scope),Modifier.weight(1f),style=MaterialTheme.typography.bodySmall)
                    TextButton(onClick={safeArea=!safeArea}){Text(stringResource(R.string.frame_canvas_safe_area)+(if(safeArea)" ✓"else ""))}
                }
                val ratios=ProjectCanvasRatios.choices.keys.toList()+listOfNotNull(ratio.takeUnless{it in ProjectCanvasRatios.choices})
                ratios.chunked(3).forEach{row->
                    Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(6.dp)){
                        row.forEach{id->
                            val aspect=(ProjectCanvasRatios.value(id)?:16.0/9).toFloat()
                            OutlinedCard(onClick={choose(id)},modifier=Modifier.weight(1f).testTag("canvas-ratio-"+id),
                                border=BorderStroke(if(id==ratio)2.dp else 1.dp,if(id==ratio)MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline)){
                                Column(Modifier.fillMaxWidth().padding(6.dp),horizontalAlignment=Alignment.CenterHorizontally){
                                    Box(Modifier.height(42.dp),contentAlignment=Alignment.Center){
                                        Box(Modifier.width((42*minOf(aspect,1f)).dp).height((42/maxOf(aspect,1f)).dp)
                                            .border(1.dp,MaterialTheme.colorScheme.onSurface,RoundedCornerShape(2.dp)))
                                    }
                                    Text(if(id=="source")stringResource(R.string.parity_original)else id,style=MaterialTheme.typography.labelMedium)
                                }
                            }
                        }
                        repeat(3-row.size){Spacer(Modifier.weight(1f))}
                    }
                }
                TextButton(onClick={custom=!custom}){Text(stringResource(R.string.frame_canvas_custom))}
                if(custom){
                    Row(verticalAlignment=Alignment.CenterVertically,horizontalArrangement=Arrangement.spacedBy(6.dp)){
                        OutlinedTextField(width,{width=it.filter{c->c in '0'..'9'}.take(4)},Modifier.weight(1f),singleLine=true,
                            keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Number),label={Text(stringResource(R.string.parity_completion_width))})
                        Text(":")
                        OutlinedTextField(height,{height=it.filter{c->c in '0'..'9'}.take(4)},Modifier.weight(1f),singleLine=true,
                            keyboardOptions=KeyboardOptions(keyboardType=KeyboardType.Number),label={Text(stringResource(R.string.parity_completion_height))})
                        val candidate=ProjectCanvasRatios.normalized("$width:$height")
                        TextButton(enabled=candidate!="source",onClick={choose(candidate);custom=false}){Text(stringResource(R.string.parity_apply))}
                    }
                    Text(stringResource(R.string.frame_canvas_custom_limit),style=MaterialTheme.typography.bodySmall)
                }
                HorizontalDivider()
                Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                    Text(stringResource(R.string.parity15_canvas_all),Modifier.weight(1f))
                    Switch(applyAll,{if(it!=applyAll){rebuildAt(cursor);applyAll=it}})
                }
                CanvasBackdropControls(backdrop,importing,{chooseBackdrop(it)},{imagePicker.launch(arrayOf("image/*"))})
            }
        },confirmButton={TextButton(enabled=!importing,modifier=Modifier.testTag("canvas-draft-confirm"),onClick={
            if(onApply(draft))kept.addAll(draft.clips.mapNotNull{it.appearance.backdrop?.imageFile})
        }){Text(stringResource(R.string.parity_apply))}},
            dismissButton={TextButton(onClick=onClose){Text(stringResource(R.string.parity_close))}})
    }
}
