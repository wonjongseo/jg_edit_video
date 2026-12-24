package com.jongseowon.frameeditor

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.*
import java.io.File
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AndroidTimelineGestureTest {
    @get:Rule val compose=createComposeRule()

    @Test fun tapSelectsWithoutSeekingAndSwipeSeeksWithoutReorder(){
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val dir=File(context.cacheDir,"timeline-test-"+UUID.randomUUID()).apply{mkdirs()}
        val repo=ProjectRepository(context,dir)
        val a=EditClip(fileName="a.mp4",end=4.0,sourceDuration=4.0)
        val b=EditClip(fileName="b.mp4",end=4.0,sourceDuration=4.0)
        val project=EditProject(createdAt="2026-12-24",clips=listOf(a,b))
        val selected=mutableStateOf<String?>(null)
        val cursor=mutableFloatStateOf(2f)
        val zoom=mutableFloatStateOf(1f)
        val moves=AtomicInteger()
        try {
            compose.setContent {
                MaterialTheme {
                    timelinePanel(project,repo,selected.value,zoom.floatValue,cursor.floatValue,false,
                        onDragBegin={},onZoom={zoom.floatValue=it},onSelect={selected.value=it},onClearSelection={selected.value=null},
                        onMove={_,_->moves.incrementAndGet()},onSeek={cursor.floatValue=it*project.duration.toFloat()},
                        onTextSelect={},onTextMove={_,_->},snapStrength=SnapStrength.OFF,laneDensity=1,waveformVisible=false,onImport={},
                        onAudioSelect={},onPipSelect={},onAudioMove={_,_->},onPipMove={_,_->},modifier=Modifier.fillMaxSize())
                }
            }
            val main=compose.onNodeWithTag("timeline-main")
            main.performTouchInput{click(center)}
            compose.runOnIdle{assertEquals(a.id,selected.value);assertEquals(2f,cursor.floatValue,.001f)}
            main.performTouchInput{swipe(Offset(width*.8f,height*.5f),Offset(width*.2f,height*.5f),durationMillis=200)}
            compose.runOnIdle{assertTrue(cursor.floatValue>2f);assertEquals(a.id,selected.value);assertEquals(0,moves.get())}
            val before=compose.runOnIdle{cursor.floatValue}
            compose.onNodeWithTag("timeline-ruler").performTouchInput{click(Offset(width*.8f,height*.5f))}
            compose.runOnIdle{assertTrue(cursor.floatValue>before);assertEquals(a.id,selected.value);assertEquals(0,moves.get())}
        } finally { dir.deleteRecursively() }
    }
}
