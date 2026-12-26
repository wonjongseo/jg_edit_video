package com.jongseowon.frameeditor

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.compose.ui.test.onAllNodesWithTag
import androidx.compose.ui.semantics.SemanticsProperties
import java.io.File
import java.util.UUID
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.EditClip
import com.jongseowon.frameeditor.model.EditProject
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AndroidUiParityTest {
    @get:Rule val compose = createComposeRule()
    private fun label(id: Int) = InstrumentationRegistry.getInstrumentation().targetContext.getString(id)

    @Test fun creationRatioConfirmsSelectedValueOnly() {
        var selected: String? = null
        val shown = mutableStateOf(true)
        compose.setContent {
            MaterialTheme {
                if (shown.value) CreationRatioWorkspace(onClose = { shown.value = false },
                    onChoose = { selected = it; shown.value = false })
            }
        }
        compose.onNodeWithText("9:16").assertIsDisplayed().performClick()
        compose.runOnIdle { assertNull(selected) }
        compose.onNodeWithText(label(R.string.tutorial_next)).performClick()
        compose.runOnIdle { assertEquals("9:16", selected); assertTrue(!shown.value) }
    }

    @Test fun creationRatioCancelDoesNotCreateProject() {
        var selected: String? = null
        var closed = false
        compose.setContent {
            MaterialTheme {
                CreationRatioWorkspace(onClose = { closed = true }, onChoose = { selected = it })
            }
        }
        compose.onNodeWithText("16:9").performClick()
        compose.onNodeWithText(label(R.string.android_shared_ui_035)).performClick()
        compose.runOnIdle { assertTrue(closed); assertNull(selected) }
    }

    @Test fun translationApplyRemainsVisibleWithLongResultsAndRequiresReadyState() {
        val ready = mutableStateOf(false)
        var applied = 0
        compose.setContent {
            MaterialTheme {
                Column(Modifier.fillMaxSize()) {
                    Column(Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState())) {
                        repeat(100) { Text("Caption " + it) }
                    }
                    TranslationApplyFooter(ready.value) { applied++ }
                }
            }
        }
        val action = compose.onNodeWithTag("subtitleTranslationApply")
        action.assertIsDisplayed().assertIsNotEnabled()
        compose.runOnIdle { ready.value = true }
        action.assertIsDisplayed().performClick()
        compose.runOnIdle { assertEquals(1, applied) }
    }

    @Test fun translatedPunctuationUsesOnlyExplicitLines() {
        val renderer = com.jongseowon.frameeditor.media.TextArtworkRenderer()
        val text = "こんにちは〜！~ ～".repeat(10)
        val item = com.jongseowon.frameeditor.model.TextOverlay(text=text,fitExplicitLines=true)
        assertEquals(1, renderer.renderedLineCount(item,360,640))
        assertEquals(2, renderer.renderedLineCount(item.copy(text=text+"\n"+text),360,640))
        assertEquals(3, renderer.renderedLineCount(item.copy(text=text+"\n\n"+text),360,640))
        assertTrue(renderer.renderedLineCount(item.copy(fitExplicitLines=false),360,640)>1)
    }

    @Test fun filterGridRoutesStableEngineIds() {
        val value = mutableStateOf("none")
        compose.setContent { MaterialTheme { Column { AndroidFilterGrid(value.value) { value.value = it } } } }
        compose.onNodeWithText(label(R.string.parity_ui_filter_mono)).performClick()
        compose.runOnIdle { assertEquals("mono", value.value) }
        compose.onNodeWithText(label(R.string.parity_ui_filter_none)).performClick()
        compose.runOnIdle { assertEquals("none", value.value) }
    }
    @Test fun canvasRatioDraftPreviewAppliesOnlyOnConfirmation(){
        val context=InstrumentationRegistry.getInstrumentation().targetContext
        val dir=File(context.cacheDir,"canvas-mode-"+UUID.randomUUID()).apply{mkdirs()}
        val repository=ProjectRepository(context,dir)
        val clip=EditClip(fileName="sample_a.mp4",end=3.0,sourceDuration=3.0)
        val project=EditProject(createdAt="2026-12-26",clips=listOf(clip),canvasRatio="16:9")
        val file=repository.assetFile(project,clip.fileName)
        file.parentFile?.mkdirs()
        context.assets.open("tutorial/"+clip.fileName).use{input->file.outputStream().use{input.copyTo(it)}}
        val shown=mutableStateOf(true)
        var result:String?=null
        val error=java.util.concurrent.atomic.AtomicReference<String?>(null)
        fun assertPreviewRatio(expected:Float){
            compose.waitUntil(30_000){error.get()!=null||compose.onAllNodesWithTag("canvas-ratio-rendered-frame").fetchSemanticsNodes().isNotEmpty()}
            assertNull(error.get())
            val bounds=compose.onNodeWithTag("canvas-ratio-rendered-frame").fetchSemanticsNode().boundsInRoot
            assertEquals(expected,bounds.width/bounds.height,.06f)
        }
        try{
            compose.setContent{
                MaterialTheme{
                    if(shown.value)CanvasRatioWorkspace(project,repository,.5,{shown.value=false},{error.set(it)}){result=it.canvasRatio;shown.value=false;true}
                }
            }
            assertPreviewRatio(16f/9f)
            val play=compose.onNodeWithTag("frame-mode-play")
            fun cursor():Double{
                val value=play.fetchSemanticsNode().config[SemanticsProperties.StateDescription]
                return value.substringBefore(':').toDouble()*60+value.substringAfter(':').toDouble()
            }
            play.performClick()
            compose.waitUntil(30_000){error.get()!=null||cursor()>=.75}
            assertNull(error.get())
            play.performClick()
            val paused=cursor()
            Thread.sleep(300)
            assertEquals("Canvas pause must preserve cursor",paused,cursor(),.12)
            compose.onNodeWithTag("canvas-ratio-9:16").performScrollTo().performClick()
            assertPreviewRatio(9f/16f)
            assertEquals("Ratio change must preserve cursor",paused,cursor(),.12)
            play.performClick()
            compose.waitUntil(30_000){error.get()!=null||cursor()>=2.97}
            assertNull(error.get())
            play.performClick()
            compose.waitUntil(30_000){error.get()!=null||cursor() in .10..1.5}
            assertNull(error.get())
            play.performClick()
            compose.runOnIdle{assertNull(result);assertEquals("16:9",project.canvasRatio)}
            compose.onNodeWithText(label(R.string.parity_close)).performClick()
            compose.runOnIdle{assertNull(result);shown.value=true}
            compose.onNodeWithTag("canvas-ratio-1:1").performScrollTo().performClick()
            assertPreviewRatio(1f)
            compose.onNodeWithText(label(R.string.parity_apply)).performClick()
            compose.runOnIdle{assertEquals("1:1",result);assertEquals("16:9",project.canvasRatio)}
        }finally{
            compose.runOnIdle{shown.value=false};compose.waitForIdle();dir.deleteRecursively()
        }
    }
}
