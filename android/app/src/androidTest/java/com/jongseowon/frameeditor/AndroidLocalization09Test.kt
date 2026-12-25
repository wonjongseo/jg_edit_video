package com.jongseowon.frameeditor

import android.content.res.Configuration
import android.os.LocaleList
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.ext.junit.runners.AndroidJUnit4
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class AndroidLocalization09Test {
    @Test fun resourceSelectionAndLegacyCatalogFollowAllSevenLocales(){
        val base=InstrumentationRegistry.getInstrumentation().targetContext
        val expected=mapOf(
            "ko" to "MP4 내보내기", "en" to "Export MP4", "ja" to "MP4を書き出す",
            "zh-Hans" to "导出 MP4", "es" to "Exportar MP4",
            "fr" to "Exporter en MP4", "de" to "MP4 exportieren")
        for((tag,title)in expected){
            val config=Configuration(base.resources.configuration)
            config.setLocales(LocaleList.forLanguageTags(tag))
            val context=base.createConfigurationContext(config)
            assertEquals(tag,title,context.getString(R.string.l10n_export_mp4))
            assertEquals(context.getString(R.string.l10n_linear),editorPresetLabel(context,"선형"))
            assertEquals(context.getString(R.string.l10n_reverse_space),
                editorFailure(context,IllegalStateException("역재생 파일 저장 공간이 부족합니다."),R.string.l10n_processing_failed))
            assertEquals(context.getString(R.string.l10n_processing_failed),
                editorFailure(context,IllegalStateException("Native decoder internal failure"),R.string.l10n_processing_failed))
            assertTrue(context.getString(R.string.l10n_caption_count,12).contains("12"))
            assertTrue(context.getString(R.string.l10n_elapsed,3L,"1 MB").contains("1 MB"))
        }
    }
}
