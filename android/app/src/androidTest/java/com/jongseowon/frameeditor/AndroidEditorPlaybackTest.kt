package com.jongseowon.frameeditor

import androidx.compose.material3.MaterialTheme
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTouchInput
import androidx.compose.ui.test.click
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.*
import java.io.File
import java.util.UUID
import java.util.concurrent.atomic.AtomicReference
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Exercises the production Compose editor and real Media3 player, not Transformer export. */
@RunWith(AndroidJUnit4::class)
class AndroidEditorPlaybackTest {
    @get:Rule val compose = createComposeRule()

    @Test fun playPauseFrameStepCrossClipEndAndReplay() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val dir = File(context.cacheDir, "editor-playback-"+UUID.randomUUID()).apply { mkdirs() }
        val repo = ProjectRepository(context,dir)
        val first = EditClip(fileName="sample_a.mp4",end=1.5,sourceDuration=3.0)
        val second = EditClip(fileName="sample_b.mp4",end=1.5,sourceDuration=3.0)
        val project = EditProject(createdAt="2026-12-24T00:00:00Z",clips=listOf(first,second),canvasRatio="16:9")
        val error = AtomicReference<String?>(null)
        val shown = androidx.compose.runtime.mutableStateOf(true)
        try {
            for(clip in project.clips) {
                val file=repo.assetFile(project,clip.fileName)
                file.parentFile?.mkdirs()
                context.assets.open("tutorial/"+clip.fileName).use{input->file.outputStream().use{input.copyTo(it)}}
            }
            repo.save(project)
            compose.setContent {
                MaterialTheme {
                    if(shown.value) EditorScreen(project,repo,landscape=false,clipTapOpensTools=true,
                        snapStrength=SnapStrength.OFF,toolOrder=AndroidToolOrder(),practiceProgress=null,
                        tutorialHighlights=false,onPracticeSave={},onPracticeScrub={_,_->},onTutorialTip={},
                        exportSuspended=false,onPreferences={},onBack={},onProjectChange={},onExport={},onImport={},
                        onError={error.set(it)})
                }
            }
            val play=compose.onNodeWithTag("frame-preview-play")
            fun time():Double {
                val s=play.fetchSemanticsNode().config[SemanticsProperties.StateDescription]
                return s.substringBefore(':').toDouble()*60+s.substringAfter(':').toDouble()
            }
            fun until(phase:String,predicate:()->Boolean) {
                try { compose.waitUntil(30_000) { error.get()!=null || predicate() } }
                catch(e:androidx.compose.ui.test.ComposeTimeoutException) {
                    throw AssertionError("$phase: cursor=${time()}, error=${error.get()}",e)
                }
                assertNull("$phase: editor playback error",error.get())
            }
            play.assertIsDisplayed().performTouchInput { click(center) }
            until("first play must advance") { time()>=.25 }
            play.assertIsDisplayed().performTouchInput { click(center) }
            val paused=time()
            Thread.sleep(350)
            assertEquals("Cursor must stop on pause",paused,time(),.12)
            compose.onNodeWithTag("frame-preview-next").performClick()
            until("next frame") { time()>=paused+.02 }
            val stepped=time()
            compose.onNodeWithTag("frame-preview-previous").performClick()
            until("previous frame") { time()<=stepped-.02 }
            play.assertIsDisplayed().performTouchInput { click(center) }
            until("cross clip boundary") { time()>=1.65 } // crosses the real media-item boundary
            until("end of composition") { time()>=2.97 && play.fetchSemanticsNode().config[SemanticsProperties.ContentDescription].contains(context.getString(R.string.l10n_play)) }
            play.assertIsDisplayed().performTouchInput { click(center) }
            until("restart after end") { time() in .10..1.4 } // end must restart, not keep resetting the cursor
            play.assertIsDisplayed().performTouchInput { click(center) }
            assertNull(error.get())
        } finally {
            // Dispose the real editor/player before deleting its source files.
            compose.runOnIdle { shown.value=false }
            compose.waitForIdle()
            dir.deleteRecursively()
        }
    }
    @Test fun inlineFilterAudioAndTextTransportPreserveCursorAndReturnToMain(){
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val dir=File(context.cacheDir,"editor-mode-playback-"+UUID.randomUUID()).apply{mkdirs()}
        val repo=ProjectRepository(context,dir)
        val clip=EditClip(fileName="sample_a.mp4",end=3.0,sourceDuration=3.0)
        val project=EditProject(createdAt="2026-12-24T00:00:00Z",clips=listOf(clip),canvasRatio="16:9")
        val error=AtomicReference<String?>(null)
        val shown=androidx.compose.runtime.mutableStateOf(true)
        try{
            val file=repo.assetFile(project,clip.fileName)
            file.parentFile?.mkdirs()
            context.assets.open("tutorial/"+clip.fileName).use{input->file.outputStream().use{input.copyTo(it)}}
            repo.save(project)
            compose.setContent{
                MaterialTheme{
                    if(shown.value)EditorScreen(project,repo,landscape=false,clipTapOpensTools=true,
                        snapStrength=SnapStrength.OFF,toolOrder=AndroidToolOrder(),practiceProgress=null,
                        tutorialHighlights=false,onPracticeSave={},onPracticeScrub={_,_->},onTutorialTip={},
                        exportSuspended=false,onPreferences={},onBack={},onProjectChange={},onExport={},onImport={},
                        onError={error.set(it)})
                }
            }
            fun cursor(tag:String):Double{
                val value=compose.onNodeWithTag(tag).fetchSemanticsNode().config[SemanticsProperties.StateDescription]
                return value.substringBefore(':').toDouble()*60+value.substringAfter(':').toDouble()
            }
            fun until(phase:String,predicate:()->Boolean){
                try{compose.waitUntil(30_000){error.get()!=null||predicate()}}
                catch(e:androidx.compose.ui.test.ComposeTimeoutException){throw AssertionError(phase,e)}
                assertNull(phase,error.get())
            }
            fun tap(tag:String){compose.onNodeWithTag(tag).assertIsDisplayed().performTouchInput{click(center)}}
            fun verifyMode(){
                val initial=cursor("frame-mode-play")
                tap("frame-mode-play")
                until("inline play advances"){cursor("frame-mode-play")>=initial+.25}
                tap("frame-mode-play")
                val paused=cursor("frame-mode-play")
                Thread.sleep(450)
                assertEquals("inline pause keeps cursor",paused,cursor("frame-mode-play"),.13)
                tap("frame-mode-play")
                until("inline resume advances from paused cursor"){cursor("frame-mode-play")>=paused+.18}
                tap("frame-mode-play")
            }
            compose.onNodeWithTag("frame-tool-FILTER").performScrollTo().performClick()
            verifyMode()
            compose.onNodeWithTag("frame-mode-seek").performTouchInput{click(center)}
            until("detail seek keeps requested midpoint"){cursor("frame-mode-play") in 1.3..1.7}
            Thread.sleep(400)
            assertTrue("seek must not reset to clip start",cursor("frame-mode-play") in 1.3..1.7)
            tap("frame-mode-play")
            until("detail reaches end"){cursor("frame-mode-play")>=2.97 && compose.onNodeWithTag("frame-mode-play").fetchSemanticsNode().config[SemanticsProperties.ContentDescription].contains(context.getString(R.string.l10n_play))}
            tap("frame-mode-play")
            until("detail restarts after end"){cursor("frame-mode-play") in .1..1.2}
            tap("frame-mode-play")
            compose.onNodeWithContentDescription(context.getString(R.string.android_shared_ui_035)).performClick()
            tap("frame-preview-play")
            until("main resumes after detail closes"){cursor("frame-preview-play")>=.25}
            tap("frame-preview-play")
            compose.onNodeWithTag("frame-tool-AUDIO").performScrollTo().performClick()
            verifyMode()
            compose.onNodeWithText(context.getString(R.string.android_shared_ui_006)).performClick()
            compose.onNodeWithText(context.getString(R.string.editor_add_text)).performClick()
            compose.onNodeWithTag("frame-mode-seek").performTouchInput{click(center)}
            until("text mode seek"){cursor("frame-mode-play") in 1.3..1.7}
            verifyMode()
            assertNull(error.get())
        }finally{
            compose.runOnIdle{shown.value=false}
            compose.waitForIdle()
            dir.deleteRecursively()
        }
    }

}
