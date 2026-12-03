package com.jongseowon.frameeditor.media

import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.jongseowon.frameeditor.model.TextDictationPolicy
import java.util.Locale

// 메인 스레드 전용. 앱의 녹음 파일 또는 오디오 레이어를 만들지 않습니다.
class TextDictationController(context: Context) {
    enum class Phase { IDLE, PREPARING, LISTENING, FINISHING }
    private val context = context.applicationContext
    private val handler = Handler(Looper.getMainLooper())
    var phase by mutableStateOf(Phase.IDLE)
        private set
    val busy get() = phase != Phase.IDLE
    private var recognizer: SpeechRecognizer? = null
    private var generation = 0L
    private var gotSpeech = false
    private var report: ((String) -> Unit)? = null

    fun isSupported(): Boolean = Build.VERSION.SDK_INT >= 31 &&
        runCatching { SpeechRecognizer.isOnDeviceRecognitionAvailable(context) }.getOrDefault(false)

    fun start(original: String, language: String, onUpdate: (String) -> Unit, onError: (String) -> Unit) {
        if (busy) return
        // EXTRA_PREFER_OFFLINE만으로는 네트워크 미사용을 보장할 수 없습니다.
        if (Build.VERSION.SDK_INT < 31 || !isSupported()) {
            onError("기기 내 음성 인식을 지원하지 않습니다. 키보드를 이용해 주세요."); return
        }
        val id = ++generation
        gotSpeech = false
        report = onError
        phase = Phase.PREPARING
        try {
            val service = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
            recognizer = service
            fun receive(results: Bundle?) {
                if (generation != id) return
                val text = results?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
                if (text.isNotBlank()) {
                    gotSpeech = true
                    onUpdate(TextDictationPolicy.appending(text, original))
                }
            }
            service.setRecognitionListener(object : RecognitionListener {
                override fun onReadyForSpeech(params: Bundle?) {
                    if (generation != id || phase != Phase.PREPARING) return
                    phase = Phase.LISTENING
                    handler.removeCallbacksAndMessages(null)
                    handler.postDelayed({ if (generation == id) stop() }, 60_000L)
                }
                override fun onBeginningOfSpeech() {
                    // 일부 서비스가 준비 콜백을 생략해도 정상 입력으로 전환합니다.
                    onReadyForSpeech(null)
                }
                override fun onRmsChanged(rmsdB: Float) {}
                override fun onBufferReceived(buffer: ByteArray?) {}
                override fun onEndOfSpeech() {
                    if (generation == id) awaitFinal(id)
                }
                override fun onError(error: Int) {
                    if (generation != id) return
                    val keepPartial = gotSpeech && (phase == Phase.FINISHING ||
                        error == SpeechRecognizer.ERROR_NO_MATCH || error == SpeechRecognizer.ERROR_SPEECH_TIMEOUT)
                    finish(id, if (keepPartial) null else errorMessage(error))
                }
                override fun onResults(results: Bundle?) {
                    if (generation != id) return
                    receive(results)
                    finish(id, if (gotSpeech) null else "말을 인식하지 못했습니다. 다시 시도해 주세요.")
                }
                override fun onPartialResults(partialResults: Bundle?) { receive(partialResults) }
                override fun onEvent(eventType: Int, params: Bundle?) {}
            })
            val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                putExtra(RecognizerIntent.EXTRA_LANGUAGE, language.ifBlank { Locale.getDefault().toLanguageTag() })
                putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
                putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
                putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 1)
            }
            handler.postDelayed({
                if (generation == id && phase == Phase.PREPARING) finish(id, "음성 인식 준비 시간이 초과되었습니다. 다시 시도해 주세요.")
            }, 15_000L)
            service.startListening(intent)
        } catch (e: Exception) {
            finish(id, "마이크를 시작하지 못했습니다: " + (e.localizedMessage ?: "음성 인식 서비스 오류"))
        }
    }

    fun stop() {
        when (phase) {
            Phase.PREPARING -> cancel()
            Phase.LISTENING -> {
                val id = generation
                awaitFinal(id)
                try { recognizer?.stopListening() } catch (_: Exception) {
                    finish(id, if (gotSpeech) null else "음성 입력을 완료하지 못했습니다.")
                }
            }
            else -> Unit
        }
    }

    private fun awaitFinal(id: Long) {
        if (phase == Phase.FINISHING || generation != id) return
        phase = Phase.FINISHING
        handler.removeCallbacksAndMessages(null)
        handler.postDelayed({
            if (generation == id) finish(id, if (gotSpeech) null else "말을 인식하지 못했습니다. 다시 시도해 주세요.")
        }, 3_000L)
    }

    fun cancel() {
        ++generation // 이전 초안에 대한 늦은 콜백 무효화
        handler.removeCallbacksAndMessages(null)
        val service = recognizer
        recognizer = null
        runCatching { service?.cancel() }
        runCatching { service?.destroy() }
        gotSpeech = false
        report = null
        phase = Phase.IDLE
    }

    private fun finish(id: Long, message: String?) {
        if (generation != id) return
        val error = report
        cancel()
        if (message != null) error?.invoke(message)
    }

    private fun errorMessage(error: Int): String = when (error) {
        SpeechRecognizer.ERROR_INSUFFICIENT_PERMISSIONS -> "설정에서 마이크 접근을 허용해 주세요."
        SpeechRecognizer.ERROR_LANGUAGE_NOT_SUPPORTED, SpeechRecognizer.ERROR_LANGUAGE_UNAVAILABLE ->
            "선택한 언어의 기기 내 음성 인식을 사용할 수 없습니다. 언어 모델을 확인하거나 다른 언어를 선택해 주세요."
        SpeechRecognizer.ERROR_NO_MATCH, SpeechRecognizer.ERROR_SPEECH_TIMEOUT -> "말을 인식하지 못했습니다. 다시 시도해 주세요."
        SpeechRecognizer.ERROR_RECOGNIZER_BUSY -> "음성 인식 서비스가 사용 중입니다. 잠시 후 다시 시도해 주세요."
        else -> "기기 내 음성 입력을 완료하지 못했습니다 (오류 $error). 다시 시도하거나 키보드를 이용해 주세요."
    }
}
