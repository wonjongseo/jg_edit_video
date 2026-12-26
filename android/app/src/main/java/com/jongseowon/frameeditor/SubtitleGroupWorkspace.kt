package com.jongseowon.frameeditor

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.jongseowon.frameeditor.model.*
import kotlinx.coroutines.*
import java.util.Locale

/** 그룹은 원문이나 다른 그룹의 행 상태를 변경하지 않는다. */
@Composable
internal fun SubtitleGroupWorkspace(project:EditProject,initialId:String?,close:()->Unit,onError:(String)->Unit,
    commit:(EditProject)->Boolean,retranslate:(String)->Unit){
    val context=LocalContext.current
    val scope=rememberCoroutineScope()
    val groups=remember(project){project.subtitleGroups()}
    var selected by remember{mutableStateOf(initialId)}
    var deleteId by remember{mutableStateOf<String?>(null)}
    var srt by remember{mutableStateOf<String?>(null)}
    val picker=rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/x-subrip")){uri->
        val content=srt;srt=null
        if(uri!=null&&content!=null)scope.launch{
            try{withContext(Dispatchers.IO){context.contentResolver.openOutputStream(uri,"wt")?.bufferedWriter(Charsets.UTF_8)?.use{it.write(content)}?:error("SRT")}}
            catch(e:CancellationException){throw e}catch(e:Exception){onError(editorFailure(context,e,R.string.parity17_group_changed))}
        }
    }
    fun action(g:SubtitleGroup,action:SubtitleGroupAction){
        val next=project.applySubtitleGroup(g,action)
        if(next==null||!commit(next))onError(context.getString(R.string.parity17_group_changed))
    }
    AndroidEditorWorkspace(onDismissRequest=close,title={Text(stringResource(R.string.parity17_manage_groups))},text={
        LazyColumn(Modifier.fillMaxSize(),verticalArrangement=Arrangement.spacedBy(8.dp)){
            if(groups.isEmpty())item{Text(stringResource(R.string.parity17_no_groups))}
            groups.forEachIndexed{i,g->
                item(key=g.id){
                    val locked=g.members.any{project.trackState(it.id).locked}
                    val hidden=g.members.all{it.subtitleHidden}
                    val groupLocked=g.members.all{it.subtitleLocked}
                    OutlinedCard(onClick={selected=if(selected==g.id)null else g.id},modifier=Modifier.fillMaxWidth()){
                        Column(Modifier.padding(12.dp)){
                            Text((i+1).toString()+" · "+g.members.size+" · "+g.members.mapNotNull{it.subtitleLanguage}.distinct().joinToString{Locale.forLanguageTag(it).displayLanguage})
                            Text(g.members.first().text,maxLines=2,fontSize=12.sp)
                        }
                    }
                    if(selected==g.id){
                        Row(horizontalArrangement=Arrangement.spacedBy(4.dp)){
                            TextButton(enabled=!locked,onClick={action(g,if(hidden)SubtitleGroupAction.SHOW else SubtitleGroupAction.HIDE)}){Text(stringResource(if(hidden)R.string.parity17_show_group else R.string.parity17_hide_group))}
                            TextButton(onClick={action(g,if(groupLocked)SubtitleGroupAction.UNLOCK else SubtitleGroupAction.LOCK)}){Text(stringResource(if(groupLocked)R.string.parity17_unlock_group else R.string.parity17_lock_group))}
                        }
                        TextButton(enabled=project.retranslationSources(g)!=null,onClick={retranslate(g.id)}){Text(stringResource(R.string.parity17_retranslate_group))}
                        TextButton(onClick={val body=SubtitleSrt.encode(g.members,project.duration);if(body.isBlank())onError(context.getString(R.string.parity17_group_changed))else{srt=body;picker.launch("FRAME.srt")}}){Text(stringResource(R.string.parity17_export_group))}
                        Row{
                            TextButton(enabled=!locked,onClick={action(g,SubtitleGroupAction.UNGROUP)}){Text(stringResource(R.string.parity17_ungroup))}
                            TextButton(enabled=!locked,onClick={deleteId=g.id}){Text(stringResource(R.string.parity17_delete_group),color=MaterialTheme.colorScheme.error)}
                        }
                    }
                }
                if(selected==g.id)items(g.members,key={it.id}){member->
                    Column(Modifier.padding(horizontal=8.dp)){
                        Text(stringResource(R.string.l10n_seconds_range,member.start,member.end),fontSize=11.sp)
                        Text(project.overlays.firstOrNull{it.id==member.subtitleSourceId}?.text.orEmpty(),fontSize=12.sp)
                        Text(member.text)
                        HorizontalDivider()
                    }
                }
            }
        }
    },confirmButton={TextButton(onClick=close){Text(stringResource(R.string.parity_close))}},dismissButton={})
    if(deleteId!=null)AlertDialog(onDismissRequest={deleteId=null},title={Text(stringResource(R.string.parity17_delete_group))},
        text={Text(stringResource(R.string.parity17_delete_group_hint))},confirmButton={TextButton(onClick={groups.firstOrNull{it.id==deleteId}?.let{action(it,SubtitleGroupAction.DELETE)};deleteId=null}){Text(stringResource(R.string.tool_order_delete))}},
        dismissButton={TextButton(onClick={deleteId=null}){Text(stringResource(R.string.parity_close))}})
}
