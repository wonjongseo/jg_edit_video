package com.jongseowon.frameeditor

import android.app.Activity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import com.jongseowon.frameeditor.data.OriginalVideoDeletion
import com.jongseowon.frameeditor.data.OriginalVideoDeletionRequest
import com.jongseowon.frameeditor.data.ProjectRepository
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun OriginalVideoDeletionDialog(repository: ProjectRepository,request: OriginalVideoDeletionRequest,
    onFinished:(Boolean)->Unit,onError:(String)->Unit) {
    val context=LocalContext.current
    val scope=rememberCoroutineScope()
    var busy by remember(request) { mutableStateOf(false) }
    var awaitingSystem by remember(request) { mutableStateOf(false) }
    val launcher=rememberLauncherForActivityResult(ActivityResultContracts.StartIntentSenderForResult()) { result ->
        awaitingSystem=false
        busy=false
        onFinished(result.resultCode==Activity.RESULT_OK)
    }
    AlertDialog(
        onDismissRequest={if(!busy)onFinished(false)},
        title={Text(stringResource(R.string.frame_original_delete_also))},
        text={Text(stringResource(R.string.frame_original_delete_warning))},
        confirmButton={TextButton(enabled=!busy,onClick={
            busy=true
            scope.launch {
                try {
                    val sources=withContext(Dispatchers.IO) { OriginalVideoDeletion.eligible(context,repository,request) }
                    if(sources.isEmpty()){
                        onFinished(false);onError(context.getString(R.string.frame_original_delete_failed))
                    } else {
                        val intent=withContext(Dispatchers.IO){OriginalVideoDeletion.systemDeleteIntent(context,sources)}
                        if(intent!=null) {
                            awaitingSystem=true
                            launcher.launch(IntentSenderRequest.Builder(intent.intentSender).build())
                        } else {
                            val deleted=withContext(Dispatchers.IO){
                                OriginalVideoDeletion.deleteDocuments(context,OriginalVideoDeletion.eligible(context,repository,request))
                            }
                            onFinished(deleted)
                            if(!deleted)onError(context.getString(R.string.frame_original_delete_failed))
                        }
                    }
                }catch(e:CancellationException){throw e}
                catch(e:Exception){awaitingSystem=false;onFinished(false);onError(context.getString(R.string.frame_original_delete_failed))}
                finally { if(!awaitingSystem)busy=false }
            }
        }){Text(stringResource(R.string.frame_original_delete_confirm))}},
        dismissButton={TextButton(enabled=!busy,onClick={onFinished(false)}){Text(stringResource(R.string.android_shared_ui_035))}}
    )
}
