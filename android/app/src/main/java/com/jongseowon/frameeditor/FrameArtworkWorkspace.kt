package com.jongseowon.frameeditor

import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.view.PixelCopy
import android.view.SurfaceView
import android.view.TextureView
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.Player
import androidx.media3.common.PlaybackException
import androidx.media3.common.util.UnstableApi
import com.jongseowon.frameeditor.media.createPreviewPlayer
import com.jongseowon.frameeditor.media.needsMultiplePreviewInputs
import androidx.media3.ui.PlayerView
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.media.DrawingArtworkRenderer
import com.jongseowon.frameeditor.media.ProjectComposition
import com.jongseowon.frameeditor.model.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@OptIn(UnstableApi::class)
@Composable
internal fun ArtworkFrame(project:EditProject,repository:ProjectRepository,time:Double,modifier:Modifier,
                         onView:(PlayerView?,Boolean)->Unit,onError:(String)->Unit,showControls:Boolean=false,overlay:@Composable (Float)->Unit={}) {
    val context=LocalContext.current
    val onReady by rememberUpdatedState(onView)
    val onFailure by rememberUpdatedState(onError)
    // 일반 편집기와 동일한 입력 수별 그래프 및 스트림 진행 정책을 사용한다.
    // 다른 초안/시간은 이전 디코더의 콜백과 분리한다.
    val player=remember(project,time) { createPreviewPlayer(context,needsMultiplePreviewInputs(project)) }
    var view by remember(player) { mutableStateOf<PlayerView?>(null) }
    var rendered by remember(player) { mutableStateOf(false) }
    var ratio by remember(player) { mutableStateOf<Float?>(null) }
    DisposableEffect(player) {
        val listener=object:Player.Listener {
            override fun onRenderedFirstFrame(){rendered=true}
            override fun onPlayerError(error:PlaybackException){
                rendered=false
                android.util.Log.e("FrameArtworkPreview","Detail preview failed: "+error.errorCodeName,error)
                onFailure(editorFailure(context,error,R.string.l10n_preview_error))
            }
        }
        player.addListener(listener)
        onDispose{view?.player=null;player.removeListener(listener);player.release();onReady(null,false)}
    }
    LaunchedEffect(player,repository) {
        try {
            val size=withContext(Dispatchers.IO){repository.canvasSize(project,720)}
            ratio=size.width.toFloat()/size.height
        }catch(e:CancellationException){throw e}catch(e:Exception){
            android.util.Log.e("FrameArtworkPreview","Canvas size failed",e)
            onFailure(editorFailure(context,e,R.string.l10n_preview_error))
        }
    }
    // 먼저 실제 PlayerView를 붙인 뒤 준비하여 첫 프레임의 표면 경쟁을 막는다.
    LaunchedEffect(player,view,repository) {
        if(view?.player!==player)return@LaunchedEffect
        rendered=false
        try {
            val review=project.copy(exportOptions=project.exportOptions.copy(height=720,fpsLimit=0,colorMode="sdr"))
            player.setComposition(ProjectComposition.build(review,repository,preview=false),PreviewSeekPolicy.framePosition(time,project.duration))
            player.prepare()
        }catch(e:CancellationException){throw e}catch(e:Exception){
            android.util.Log.e("FrameArtworkPreview","Detail preview preparation failed",e)
            onFailure(editorFailure(context,e,R.string.l10n_preview_error))
        }
    }
    LaunchedEffect(view,rendered){onReady(view,rendered)}
    BoxWithConstraints(modifier.background(Color.Black),contentAlignment=Alignment.Center){
        val aspect=ratio
        if(aspect!=null && maxWidth>0.dp && maxHeight>0.dp) {
            val w=minOf(maxWidth,maxHeight*aspect);val h=w/aspect
            Box(Modifier.size(w,h)) {
                key(player){
                    AndroidView(factory={ctx->PlayerView(ctx).apply { this.player=player;useController=showControls;view=this }},
                        update={if(it.player!==player)it.player=player;it.useController=showControls;if(view!==it)view=it},
                        onRelease={it.player=null},modifier=Modifier.fillMaxSize())
                }
                overlay(aspect)
            }
        }else CircularProgressIndicator()
    }
}

@Composable
internal fun FrameCaptureWorkspace(project:EditProject,repository:ProjectRepository,initialTime:Double,dismiss:()->Unit,onError:(String)->Unit,commit:(EditProject)->Boolean,initialFreeze:Boolean=false) {
    val context=LocalContext.current
    val scope=rememberCoroutineScope()
    var view by remember { mutableStateOf<PlayerView?>(null) }
    var ready by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var sourceOnly by remember { mutableStateOf(false) }
    var time by remember { mutableDoubleStateOf(initialTime.coerceIn(0.0,project.duration)) }
    var freezeMode by remember { mutableStateOf(initialFreeze) }
    var freezeSeconds by remember { mutableFloatStateOf(3f) }
    val location=MainClipIndex(project.clips).locate(time)
    val freezeClip=location?.clip?.takeIf{!it.isImage&&project.validCompounds().none{g->it.id in g.members}}
    var captured by remember { mutableStateOf<Bitmap?>(null) }
    val picker=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("image/png")) { uri ->
        val bitmap=captured;captured=null
        if(bitmap==null){busy=false}
        else if(uri==null){bitmap.recycle();busy=false}
        else scope.launch {
            try{withContext(Dispatchers.IO){context.contentResolver.openOutputStream(uri)?.use { check(bitmap.compress(Bitmap.CompressFormat.PNG,100,it)) }?:error("Cannot open destination")}}
            catch(e:CancellationException){throw e}catch(e:Exception){onError(editorFailure(context,e,R.string.l10n_save_failed))}
            finally{bitmap.recycle();busy=false}
        }
    }
    fun finish(bitmap:Bitmap, destination:Int) {
        if(destination==0){captured=bitmap;picker.launch("FRAME.png");return}
        scope.launch {
            val name="capture_"+java.util.UUID.randomUUID()+".png"
            val file=repository.assetFile(project,name)
            var keep=false
            try {
                withContext(Dispatchers.IO){file.parentFile?.mkdirs();file.outputStream().use{check(bitmap.compress(Bitmap.CompressFormat.PNG,100,it))}}
                val still=EditClip(fileName=name,end=3.0,sourceDuration=3.0,isImage=true)
                val updated=if(destination==3){
                    val at=MainClipIndex(project.clips).locate(time)
                    if(at==null||at.clip.isImage)null else project.insertFreeze(at.clip.id,at.source,name,freezeSeconds.toDouble())
                }else if(destination==1)project.insertStillAtCursor(time,still) else {
                    val start=time.coerceIn(0.0,(project.duration-.05).coerceAtLeast(0.0))
                    val length=minOf(3.0,project.duration-start)
                    if(length<.05)null else project.copy(videoLayers=project.videoLayers+VideoLayer(clip=still.copy(end=length,sourceDuration=length),start=start))
                }
                if(updated!=null&&commit(updated)){keep=true;dismiss()}
            }catch(e:CancellationException){throw e}catch(e:Exception){onError(editorFailure(context,e,R.string.l10n_capture_error))}
            finally{if(!keep)file.delete();bitmap.recycle();busy=false}
        }
    }
    fun capture(destination:Int){
        if(busy)return
        if(sourceOnly||destination==3){
            busy=true
            scope.launch {
                try{
                    val bitmap=withContext(Dispatchers.IO){
                        val location=requireNotNull(MainClipIndex(project.clips).locate(time))
                        val clip=location.clip
                        val file=repository.mediaFile(project,clip)
                        if(clip.isImage) requireNotNull(android.graphics.BitmapFactory.decodeFile(file.absolutePath)) else {
                            val r=android.media.MediaMetadataRetriever()
                            try{
                                r.setDataSource(file.absolutePath)
                                val source=location.source.coerceIn(clip.start,(clip.end-.001).coerceAtLeast(clip.start))
                                requireNotNull(r.getFrameAtTime((source*1_000_000).toLong(),android.media.MediaMetadataRetriever.OPTION_CLOSEST))
                            }finally{r.release()}
                        }
                    }
                    finish(bitmap,destination)
                }catch(e:CancellationException){busy=false;throw e}catch(e:Exception){busy=false;onError(editorFailure(context,e,R.string.l10n_capture_error))}
            }
            return
        }
        val surface=view?.videoSurfaceView?:return
        if(!ready||surface.width<=0||surface.height<=0)return
        busy=true
        try {
            if(surface is TextureView){
                val bitmap=surface.bitmap?:error("Frame unavailable");finish(bitmap,destination)
            }else if(surface is SurfaceView){
                val bitmap=Bitmap.createBitmap(surface.width,surface.height,Bitmap.Config.ARGB_8888)
                PixelCopy.request(surface,bitmap,{result->
                    if(result==PixelCopy.SUCCESS){finish(bitmap,destination)}
                    else{bitmap.recycle();busy=false;onError(context.getString(R.string.l10n_capture_error))}
                },Handler(Looper.getMainLooper()))
            }else error("Unsupported preview surface")
        }catch(e:Exception){busy=false;captured?.recycle();captured=null;onError(editorFailure(context,e,R.string.l10n_capture_error))}
    }
    AndroidEditorWorkspace(onDismissRequest={if(!busy)dismiss()},title={Text(stringResource(R.string.frame_tools))},
        text={Column(Modifier.fillMaxSize(),verticalArrangement=Arrangement.spacedBy(12.dp)){
            ArtworkFrame(project,repository,time,Modifier.fillMaxWidth().weight(1f),{v,r->view=v;ready=r},onError)
            Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){
                FilterChip(!freezeMode,{freezeMode=false},{Text(stringResource(R.string.parity_completion_capture))},enabled=!busy)
                FilterChip(freezeMode,{freezeMode=true},{Text(stringResource(R.string.parity_completion_freeze))},enabled=!busy&&freezeClip!=null)
            }
            if(freezeMode && freezeClip!=null){
                val start=MainClipIndex(project.clips).start(freezeClip.id)?:0.0
                Slider(time.toFloat(),{time=it.toDouble()},enabled=!busy,valueRange=start.toFloat()..(start+freezeClip.duration-.00001).coerceAtLeast(start+.000001).toFloat())
                var input by remember{mutableStateOf<String?>(null)}
                OutlinedTextField(input?:String.format(java.util.Locale.US,"%.1f",freezeSeconds),{v->input=v;v.toFloatOrNull()?.takeIf{it in .5f..60f}?.let{freezeSeconds=it}},
                    label={Text(stringResource(R.string.l10n_duration))},enabled=!busy,singleLine=true,keyboardOptions=androidx.compose.foundation.text.KeyboardOptions(keyboardType=androidx.compose.ui.text.input.KeyboardType.Decimal))
                Slider(freezeSeconds,{freezeSeconds=it;input=null},enabled=!busy,valueRange=.5f..60f)
                Row(Modifier.horizontalScroll(rememberScrollState())){listOf(1f,3f,5f,10f,30f,60f).forEach{v->TextButton(enabled=!busy,onClick={freezeSeconds=v;input=null}){Text(v.toInt().toString())}}}
            }
            if(!freezeMode) {
            Row(horizontalArrangement=Arrangement.spacedBy(8.dp)){
                FilterChip(!sourceOnly,{sourceOnly=false},{Text(stringResource(R.string.capture_composite_frame))},enabled=!busy)
                FilterChip(sourceOnly,{sourceOnly=true},{Text(stringResource(R.string.capture_source_frame))},enabled=!busy)
            }
            if(!sourceOnly)Text(stringResource(R.string.parity_completion_capture_notice),style=MaterialTheme.typography.bodySmall)
            Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(6.dp)){
                OutlinedButton(enabled=(ready||sourceOnly)&&!busy,onClick={capture(1)},modifier=Modifier.weight(1f)){Text(stringResource(R.string.capture_insert_main))}
                OutlinedButton(enabled=(ready||sourceOnly)&&!busy,onClick={capture(2)},modifier=Modifier.weight(1f)){Text(stringResource(R.string.capture_add_overlay))}
            }
            }
            if(busy)LinearProgressIndicator(Modifier.fillMaxWidth())
        }},confirmButton={TextButton(enabled=!busy&&(if(freezeMode)freezeClip!=null else ready||sourceOnly),onClick={capture(if(freezeMode)3 else 0)}){Text(stringResource(if(freezeMode)R.string.parity_apply else R.string.android_shared_ui_031))}},
        dismissButton={TextButton(enabled=!busy,onClick=dismiss){Text(stringResource(R.string.android_shared_ui_035))}})
}

@Composable
internal fun DrawingEditorWorkspace(project:EditProject,repository:ProjectRepository,time:Double,existing:TextOverlay?,
                                    dismiss:()->Unit,onError:(String)->Unit,commit:(DrawingDocument)->Boolean) {
    var document by remember(existing?.id) { mutableStateOf(existing?.drawing?:DrawingDocument()) }
    val undo=remember { mutableStateListOf<DrawingDocument>() };val redo=remember { mutableStateListOf<DrawingDocument>() }
    var tool by remember { mutableStateOf("pen") }
    var color by remember { mutableLongStateOf(0xFFFFFFFF) }
    var width by remember { mutableFloatStateOf(.012f) }
    var opacity by remember { mutableFloatStateOf(1f) }
    var live by remember { mutableStateOf<DrawingStroke?>(null) }
    var ready by remember { mutableStateOf(false) }
    fun change(next:DrawingDocument){if(next==document)return;undo.add(document);if(undo.size>30)undo.removeAt(0);redo.clear();document=next}
    val background=remember(project,existing?.id){project.copy(overlays=project.overlays.filterNot { it.id==existing?.id })}
    val currentTool by rememberUpdatedState(tool);val currentColor by rememberUpdatedState(color)
    val currentWidth by rememberUpdatedState(width);val currentOpacity by rememberUpdatedState(opacity)
    val currentDocument by rememberUpdatedState(document)
    val apply by rememberUpdatedState<(DrawingDocument)->Unit>(::change)
    AndroidEditorWorkspace(onDismissRequest=dismiss,title={Text(stringResource(R.string.parity_completion_drawing))},
        text={Column(Modifier.fillMaxSize(),verticalArrangement=Arrangement.spacedBy(8.dp)){
            ArtworkFrame(background,repository,time,Modifier.weight(1f).fillMaxWidth(),{_,r->ready=r},onError){aspect->
                Canvas(Modifier.fillMaxSize().pointerInput(aspect,ready){
                    if(!ready)return@pointerInput
                    awaitEachGesture {
                        val down=awaitFirstDown();down.consume()
                        fun point(x:Float,y:Float)=DrawingPoint((x/size.width.coerceAtLeast(1)).coerceIn(0f,1f),(y/size.height.coerceAtLeast(1)).coerceIn(0f,1f))
                        val first=point(down.position.x,down.position.y)
                        val kind=currentTool
                        if(kind=="eraser"){apply(currentDocument.erase(first,aspect))}
                        else{
                            val points=mutableListOf(first)
                            val stroke=DrawingStroke(kind,currentColor,currentWidth,currentOpacity,emptyList())
                            live=stroke.copy(points=points.toList())
                            try {
                                do {
                                    val event=awaitPointerEvent()
                                    val change=event.changes.firstOrNull { it.id==down.id }?:break
                                    val p=point(change.position.x,change.position.y)
                                    if(points.size<2048&&points.last()!=p){points.add(p);live=stroke.copy(points=points.toList())}
                                    change.consume()
                                }while(change.pressed)
                                apply(currentDocument.append(stroke.copy(points=points.toList())))
                            }finally{live=null}
                        }
                    }
                }) {
                    val doc=live?.let { document.copy(strokes=document.strokes+it) }?:document
                    DrawingArtworkRenderer.draw(drawContext.canvas.nativeCanvas,doc,size.width.toInt(),size.height.toInt())
                }
            }
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(4.dp)){
                listOf("pen" to R.string.parity_completion_pen,"brush" to R.string.parity_completion_brush,
                    "highlighter" to R.string.parity_completion_highlighter,"neon" to R.string.parity_completion_neon,"eraser" to R.string.parity_completion_eraser).forEach { (id,res)->
                    FilterChip(selected=tool==id,onClick={tool=id},label={Text(stringResource(res))})
                }
            }
            Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(4.dp)){
                listOf(0xFFFFFFFFL,0xFF000000L,0xFFFF355EL,0xFFFFD740L,0xFF5CFF86L,0xFF57C7FFL,0xFFB78BFFL).forEach { value->
                    FilterChip(selected=color==value,onClick={color=value},label={Box(Modifier.size(20.dp).background(Color(value)))})
                }
            }
            Row(verticalAlignment=Alignment.CenterVertically){Text(stringResource(R.string.parity_completion_width));Slider(width,{width=it},Modifier.weight(1f),valueRange=.002f..08f)}
            Row(verticalAlignment=Alignment.CenterVertically){Text(stringResource(R.string.android_shared_ui_013));Slider(opacity,{opacity=it},Modifier.weight(1f),valueRange=.1f..1f)}
            Row(Modifier.horizontalScroll(rememberScrollState())){
                TextButton(enabled=undo.isNotEmpty(),onClick={redo.add(document);document=undo.removeAt(undo.lastIndex)}){Text(stringResource(R.string.editor_undo))}
                TextButton(enabled=redo.isNotEmpty(),onClick={undo.add(document);document=redo.removeAt(redo.lastIndex)}){Text(stringResource(R.string.editor_redo))}
                TextButton(enabled=document.strokes.isNotEmpty(),onClick={change(DrawingDocument())}){Text(stringResource(R.string.parity_completion_clear))}
            }
        }},confirmButton={TextButton(enabled=document.strokes.isNotEmpty(),onClick={commit(document)}){Text(stringResource(R.string.android_shared_ui_027))}},
        dismissButton={TextButton(onClick=dismiss){Text(stringResource(R.string.android_shared_ui_035))}})
}
