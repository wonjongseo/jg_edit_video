package com.jongseowon.frameeditor

import android.content.Intent
import android.media.MediaMetadataRetriever
import androidx.lifecycle.Lifecycle
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.media.ExportJobs
import com.jongseowon.frameeditor.media.FrameExportService
import com.jongseowon.frameeditor.model.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import android.os.SystemClock

@RunWith(AndroidJUnit4::class)
class AndroidForegroundExportTest {
    @Test fun realExportFinishesWhenActivityIsBackgrounded(){
        val instrumentation=InstrumentationRegistry.getInstrumentation()
        val context=instrumentation.targetContext
        val repository=ProjectRepository(context)
        val clip=EditClip(fileName="sample_a.mp4",end=2.0,sourceDuration=3.0)
        val project=EditProject(createdAt="2026-12-26",clips=listOf(clip),canvasRatio="1:1",
            exportOptions=ExportOptions(height=320,fpsLimit=30,bitrateMbps=2))
        val file=repository.assetFile(project,clip.fileName)
        file.parentFile?.mkdirs()
        context.assets.open("tutorial/"+clip.fileName).use{input->file.outputStream().use{input.copyTo(it)}}
        val scenario=ActivityScenario.launch(MainActivity::class.java)
        try{
            scenario.onActivity{activity->
                assertEquals(ExportJobs.State.Idle,ExportJobs.state.value)
                ExportJobs.start(activity,project)
                assertTrue(ExportJobs.state.value is ExportJobs.State.Running)
            }
            scenario.moveToState(Lifecycle.State.CREATED)
            val deadline=SystemClock.elapsedRealtime()+120_000
            while(ExportJobs.state.value is ExportJobs.State.Running&&SystemClock.elapsedRealtime()<deadline)Thread.sleep(100)
            val state=ExportJobs.state.value
            assertTrue("Foreground job result: "+state,state is ExportJobs.State.Complete)
            val complete=state as ExportJobs.State.Complete
            assertTrue(complete.file.length()>0)
            val reader=MediaMetadataRetriever()
            try{
                reader.setDataSource(complete.file.absolutePath)
                assertEquals("320",reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH))
                assertEquals("320",reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT))
                assertTrue((reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()?:0)>1500)
            }finally{reader.release()}
            scenario.moveToState(Lifecycle.State.RESUMED)
            assertEquals(complete.id,(ExportJobs.state.value as ExportJobs.State.Complete).id)
        }finally{
            instrumentation.runOnMainSync{
                when(val state=ExportJobs.state.value){
                    is ExportJobs.State.Complete->{state.file.delete();ExportJobs.acknowledge(context,state.id)}
                    is ExportJobs.State.Running->context.stopService(Intent(context,FrameExportService::class.java))
                    else->ExportJobs.acknowledge(context)
                }
            }
            scenario.close()
            file.parentFile?.deleteRecursively()
        }
    }
}
