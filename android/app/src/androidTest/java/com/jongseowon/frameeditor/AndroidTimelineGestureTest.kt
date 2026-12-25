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

    @Test fun selectedTrimHandleConsumesOnlyItsOwnDrag(){
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val dir=File(context.cacheDir,"trim-test-"+UUID.randomUUID()).apply{mkdirs()}
        val repo=ProjectRepository(context,dir)
        val clip=EditClip(fileName="a.mp4",start=1.0,end=5.0,sourceDuration=6.0)
        val project=EditProject(createdAt="2026-12-25",clips=listOf(clip))
        val cursor=mutableFloatStateOf(1f)
        val trims=java.util.concurrent.atomic.AtomicReference<Triple<String,Boolean,Double>?>(null)
        val moves=AtomicInteger()
        try {
            compose.setContent {
                MaterialTheme {
                    timelinePanel(project,repo,clip.id,1f,cursor.floatValue,false,
                        onDragBegin={},onZoom={},onSelect={},onClearSelection={},
                        onMove={_,_->moves.incrementAndGet()},onSeek={cursor.floatValue=it*project.duration.toFloat()},
                        onTextSelect={},onTextMove={_,_->},snapStrength=SnapStrength.OFF,laneDensity=1,waveformVisible=false,onImport={},
                        onAudioSelect={},onPipSelect={},onAudioMove={_,_->},onPipMove={_,_->},
                        modifier=Modifier.fillMaxSize(),onTrimEdge={id,leading,delta->trims.set(Triple(id,leading,delta))})
                }
            }
            val handle=compose.onNodeWithTag("timeline-trim-"+clip.id+"-start")
            handle.assertExists()
            handle.performTouchInput { swipe(center,center+Offset(60f,0f),durationMillis=250) }
            compose.runOnIdle {
                val trim=trims.get()
                assertNotNull("edge drag must produce a trim",trim)
                assertEquals(clip.id,trim!!.first)
                assertTrue(trim.second)
                assertTrue(trim.third>0.0)
                assertEquals(1f,cursor.floatValue,.001f)
                assertEquals(0,moves.get())
            }
            val main=compose.onNodeWithTag("timeline-main")
            main.performTouchInput { swipe(Offset(width*.5f,height*.5f),Offset(width*.25f,height*.5f),durationMillis=180) }
            compose.runOnIdle {
                assertTrue("a non-edge drag still scrubs",cursor.floatValue>1f)
                assertEquals(0,moves.get())
            }
        } finally {dir.deleteRecursively()}
    }
    @Test fun longPressAndVerticalDragDropsOnCompatibleLane(){
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val dir=File(context.cacheDir,"lane-test-"+UUID.randomUUID()).apply{mkdirs()}
        val repo=ProjectRepository(context,dir)
        val clip=EditClip(fileName="main.mp4",end=8.0,sourceDuration=8.0)
        val a=TextOverlay(id="a",text="A",start=0.0,end=4.0)
        val b=TextOverlay(id="b",text="B",start=1.0,end=5.0)
        val initial=EditProject(createdAt="2026-12-25",clips=listOf(clip),overlays=listOf(a,b))
        val project=mutableStateOf(initial)
        val drops=AtomicInteger()
        try{
            compose.setContent{
                MaterialTheme{
                    timelinePanel(project.value,repo,null,1f,2f,false,
                        onDragBegin={},onZoom={},onSelect={},onClearSelection={},
                        onMove={_,_->},onSeek={},onTextSelect={},onTextMove={_,_->},
                        snapStrength=SnapStrength.OFF,laneDensity=1,waveformVisible=false,onImport={},
                        onAudioSelect={},onPipSelect={},onAudioMove={_,_->},onPipMove={_,_->},
                        modifier=Modifier.fillMaxSize(),onLaneDrop={id,target,delta->
                            project.value=project.value.dragLaneItem(id,target,delta);drops.incrementAndGet()
                        })
                }
            }
            val source=compose.onNodeWithTag("timeline-layer-b")
            val dest=compose.onNodeWithTag("timeline-layer-a")
            val dy=dest.fetchSemanticsNode().boundsInRoot.center.y-source.fetchSemanticsNode().boundsInRoot.center.y
            source.performTouchInput{
                down(center)
                advanceEventTime(700)
                moveTo(center+Offset(0f,dy))
                up()
            }
            compose.runOnIdle{
                assertEquals(1,drops.get())
                assertEquals(initial.trackId(a.id),project.value.trackId(b.id))
                assertNotEquals(project.value.trackId(a.id),project.value.trackId(b.id))
            }
        }finally{dir.deleteRecursively()}
    }
}
