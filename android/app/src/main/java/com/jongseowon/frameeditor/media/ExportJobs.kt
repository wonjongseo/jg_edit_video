package com.jongseowon.frameeditor.media

import android.app.*
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.os.SystemClock
import com.jongseowon.frameeditor.MainActivity
import com.jongseowon.frameeditor.R
import com.jongseowon.frameeditor.editorFailure
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.data.OriginalVideoDeletion
import com.jongseowon.frameeditor.model.OriginalVideoSource
import org.json.JSONArray
import com.jongseowon.frameeditor.model.EditProject
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.io.File
import java.util.UUID

/** Process-scoped export ownership: activity recreation never cancels a real export.
 * A killed process is not resumed; completed output is retained in a private file. */
internal object ExportJobs {
    data class Request(val id:String,val project:EditProject,val output:File)
    sealed interface State {
        data object Idle:State
        data class Running(val id:String,val progress:ExportProgress=ExportProgress()):State
        data class Complete(val id:String,val file:File,val name:String,val progress:ExportProgress,val projectId:String?=null,val originals:List<OriginalVideoSource> = emptyList()):State
        data class Failed(val id:String,val message:String):State
        data object Cancelled:State
    }
    private val mutable=MutableStateFlow<State>(State.Idle)
    val state=mutable.asStateFlow()
    private var pending:Request?=null
    private const val PREFS="frame_export_job"
    private fun prefs(context:Context)=context.getSharedPreferences(PREFS,Context.MODE_PRIVATE)
    fun recover(context:Context){
        if(mutable.value!=State.Idle)return
        val p=prefs(context)
        val id=p.getString("id",null)?:return
        val name=p.getString("name","FRAME.mp4")?:"FRAME.mp4"
        val file=File(context.filesDir,"pending-exports/"+id+".mp4")
        when(p.getString("status",null)){
            "complete"->if(file.isFile&&file.length()>0)mutable.value=State.Complete(id,file,name,ExportProgress(1f,bytes=file.length(),summary=p.getString("summary",null)),p.getString("projectId",null),runCatching { val a=JSONArray(p.getString("originals","[]") ?: "[]"); (0 until a.length()).mapNotNull { a.optJSONObject(it)?.let(OriginalVideoDeletion::decode) } }.getOrDefault(emptyList()))
                else{p.edit().clear().apply();mutable.value=State.Failed(id,context.getString(R.string.frame_export_interrupted))}
            "running"->{file.delete();p.edit().clear().apply();mutable.value=State.Failed(id,context.getString(R.string.frame_export_interrupted))}
        }
    }
    fun start(context:Context,project:EditProject){
        check(mutable.value !is State.Running&&mutable.value !is State.Complete){context.getString(R.string.frame_export_pending)}
        val directory=File(context.filesDir,"pending-exports")
        check(directory.isDirectory||directory.mkdirs())
        val id=UUID.randomUUID().toString()
        val req=Request(id,project,File(directory,id+".mp4"))
        check(prefs(context).edit().clear().putString("id",id).putString("name",project.name+".mp4").putString("status","running").putString("projectId",project.id)
            .putString("originals",JSONArray().apply { OriginalVideoDeletion.exportSources(project).forEach { put(OriginalVideoDeletion.encode(it)) } }.toString()).commit())
        pending=req
        mutable.value=State.Running(id)
        try{context.startForegroundService(Intent(context,FrameExportService::class.java).setAction("start").putExtra("id",id))}
        catch(e:Exception){pending=null;mutable.value=State.Idle;prefs(context).edit().clear().apply();throw e}
    }
    fun take(id:String?):Request?=pending?.takeIf{it.id==id}?.also{pending=null}
    fun progress(id:String,value:ExportProgress){if((mutable.value as? State.Running)?.id==id)mutable.value=State.Running(id,value)}
    fun complete(context:Context,req:Request,progress:ExportProgress){
        if((mutable.value as? State.Running)?.id!=req.id)return
        val p=prefs(context)
        val saved=p.edit().putString("status","complete").putString("summary",progress.summary).commit()
        if(saved)mutable.value=State.Complete(req.id,req.output,req.project.name+".mp4",progress,req.project.id,OriginalVideoDeletion.exportSources(req.project))
        else{req.output.delete();fail(context,req,context.getString(R.string.frame_export_interrupted))}
    }
    fun fail(context:Context,req:Request,message:String){
        if((mutable.value as? State.Running)?.id!=req.id)return
        req.output.delete()
        prefs(context).edit().clear().apply()
        mutable.value=State.Failed(req.id,message)
    }
    fun cancelled(context:Context,req:Request?){
        req?.output?.delete();pending?.output?.delete();pending=null
        prefs(context).edit().clear().apply();mutable.value=State.Cancelled
    }
    fun cancel(context:Context){val active=mutable.value as? State.Running?:return;context.startService(Intent(context,FrameExportService::class.java).setAction("cancel").putExtra("id",active.id))}
    fun acknowledge(context:Context,id:String?=null){
        when(val s=mutable.value){
            is State.Complete->if(s.id==id){prefs(context).edit().clear().apply();mutable.value=State.Idle}
            is State.Failed->if(id==null||s.id==id)mutable.value=State.Idle
            State.Cancelled->mutable.value=State.Idle
            else->Unit
        }
    }
}

class FrameExportService:Service(){
    companion object{private const val CHANNEL="frame_export";private const val NOTIFICATION=7041}
    private var request:ExportJobs.Request?=null
    private var renderer:MediaRenderer?=null
    private var lock:PowerManager.WakeLock?=null
    private var progress=ExportProgress()
    private var lastUpdate=0L
    private val manager get()=requireNotNull(getSystemService(NotificationManager::class.java))
    override fun onBind(intent:Intent?):IBinder?=null
    override fun onCreate(){
        super.onCreate()
        manager.createNotificationChannel(NotificationChannel(CHANNEL,getString(R.string.frame_export_channel),NotificationManager.IMPORTANCE_LOW))
    }
    private fun notification(running:Boolean,title:String,body:String,progress:ExportProgress?=null):Notification{
        val launch=PendingIntent.getActivity(this,7042,Intent(this,MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val builder=Notification.Builder(this,CHANNEL).setSmallIcon(android.R.drawable.stat_sys_upload).setContentTitle(title)
            .setContentText(body).setContentIntent(launch).setOnlyAlertOnce(true).setOngoing(running).setAutoCancel(!running)
        if(running){
            val fraction=progress?.fraction
            builder.setProgress(100,((fraction?:0f)*100).toInt().coerceIn(0,100),fraction==null)
            val cancel=PendingIntent.getService(this,7043,Intent(this,FrameExportService::class.java).setAction("cancel").putExtra("id",request?.id),PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            builder.addAction(Notification.Action.Builder(null,getString(R.string.android_shared_ui_035),cancel).build())
        }
        return builder.build()
    }
    override fun onStartCommand(intent:Intent?,flags:Int,startId:Int):Int{
        if(intent?.action=="cancel"){
            val active=ExportJobs.state.value as? ExportJobs.State.Running
            if(active!=null&&intent.getStringExtra("id")==active.id)cancelActive()else if(request==null)stopSelf()
            return START_NOT_STICKY
        }
        if(request!=null)return START_NOT_STICKY
        val req=ExportJobs.take(intent?.getStringExtra("id"))?:run{stopSelf();return START_NOT_STICKY}
        request=req
        val notice=notification(true,getString(R.string.frame_export_channel),req.project.name)
        try{
            if(Build.VERSION.SDK_INT>=35)startForeground(NOTIFICATION,notice,ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING)
            else if(Build.VERSION.SDK_INT>=29)startForeground(NOTIFICATION,notice,ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
            else startForeground(NOTIFICATION,notice)
            val power=requireNotNull(getSystemService(PowerManager::class.java))
            lock=power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK,"FRAME:Export").apply{setReferenceCounted(false);acquire(6*60*60*1000L)}
            renderer=MediaRenderer(applicationContext,ProjectRepository(applicationContext))
            renderer!!.export(req.project,req.output,{p->
                progress=p;ExportJobs.progress(req.id,p)
                val now=SystemClock.elapsedRealtime()
                if(now-lastUpdate>=750){lastUpdate=now;runCatching{manager.notify(NOTIFICATION,notification(true,getString(R.string.frame_export_channel),req.project.name,p))}}
            }){result->
                if(request?.id==req.id){
                    request=null
                    val success=result.isSuccess
                    if(success)ExportJobs.complete(this,req,progress)else ExportJobs.fail(this,req,result.exceptionOrNull()?.let{editorFailure(this,it,R.string.frame_export_failed)}?:getString(R.string.frame_export_failed))
                    stopForeground(STOP_FOREGROUND_REMOVE)
                    val completed=ExportJobs.state.value is ExportJobs.State.Complete
                    runCatching{manager.notify(NOTIFICATION,notification(false,getString(if(completed)R.string.export_complete_title else R.string.frame_export_failed),req.project.name))}
                    stopSelf()
                }
            }
        }catch(e:Exception){
            request=null;renderer?.cancel();ExportJobs.fail(this,req,editorFailure(this,e,R.string.frame_export_failed))
            stopForeground(STOP_FOREGROUND_REMOVE);stopSelf()
        }
        return START_NOT_STICKY
    }
    private fun cancelActive(){
        val req=request;request=null
        renderer?.cancel();ExportJobs.cancelled(this,req)
        stopForeground(STOP_FOREGROUND_REMOVE);stopSelf()
    }
    override fun onTimeout(startId:Int,fgsType:Int){
        val req=request;request=null;renderer?.cancel()
        if(req!=null)ExportJobs.fail(this,req,getString(R.string.frame_export_interrupted))
        stopForeground(STOP_FOREGROUND_REMOVE);stopSelf()
    }
    override fun onDestroy(){
        val req=request;request=null
        renderer?.cancel()
        if(req!=null)ExportJobs.fail(this,req,getString(R.string.frame_export_interrupted))
        lock?.let{if(it.isHeld)it.release()};lock=null
        super.onDestroy()
    }
}
