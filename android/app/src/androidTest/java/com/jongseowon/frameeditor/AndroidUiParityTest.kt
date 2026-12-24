package com.jongseowon.frameeditor

import androidx.compose.foundation.layout.Column
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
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

    @Test fun filterGridRoutesStableEngineIds() {
        val value = mutableStateOf("none")
        compose.setContent { MaterialTheme { Column { AndroidFilterGrid(value.value) { value.value = it } } } }
        compose.onNodeWithText(label(R.string.parity_ui_filter_mono)).performClick()
        compose.runOnIdle { assertEquals("mono", value.value) }
        compose.onNodeWithText(label(R.string.parity_ui_filter_none)).performClick()
        compose.runOnIdle { assertEquals("none", value.value) }
    }
}
