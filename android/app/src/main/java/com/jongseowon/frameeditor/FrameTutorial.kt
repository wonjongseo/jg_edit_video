package com.jongseowon.frameeditor

import android.content.Context
import android.content.SharedPreferences
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.EditClip
import com.jongseowon.frameeditor.model.EditProject
import java.io.File
import java.time.Instant
import java.util.UUID
import kotlin.math.abs

internal object AndroidTutorialPreferences {
    const val AUTO_INTRO = "tutorial.autoIntro.v1"
    const val HOME = "tutorial.home.v1"
    const val TIPS = "tutorial.tips.v1"
    const val HIGHLIGHTS = "tutorial.highlights.v1"
    const val INTRO_SEEN = "tutorial.introSeen.v1"
    const val COMPLETED = "tutorial.completed.v1"
    const val SEEN_TIPS = "tutorial.seenTips.v1"
    fun ids(prefs: SharedPreferences, key: String) = prefs.getStringSet(key, emptySet()).orEmpty().toSet()
    fun mark(prefs: SharedPreferences, key: String, id: String) {
        prefs.edit().putStringSet(key, ids(prefs, key) + id).apply()
    }
    fun reset(prefs: SharedPreferences) {
        prefs.edit().remove(INTRO_SEEN).remove(COMPLETED).remove(SEEN_TIPS).apply()
    }
}

internal enum class AndroidTutorialTopic(val title: Int, val detail: Int) {
    BASIC(R.string.tutorial_basic, R.string.tutorial_help_basic),
    TIMELINE(R.string.tutorial_timeline, R.string.tutorial_help_timeline),
    VIDEO(R.string.tutorial_video, R.string.tutorial_help_video_android),
    TEXT(R.string.tutorial_text, R.string.tutorial_help_text),
    STICKERS(R.string.tutorial_stickers, R.string.tutorial_help_stickers),
    EFFECTS(R.string.tutorial_effects, R.string.tutorial_help_effects),
    AUDIO(R.string.tutorial_audio, R.string.tutorial_help_audio),
    LAYERS(R.string.tutorial_layers, R.string.tutorial_help_layers),
    MOTION(R.string.tutorial_motion, R.string.tutorial_help_motion),
    SMART(R.string.tutorial_smart, R.string.tutorial_help_smart),
    PREFERENCES(R.string.tutorial_preferences, R.string.tutorial_help_preferences),
    EXPORT(R.string.tutorial_export, R.string.tutorial_help_export);
    val lesson: AndroidTutorialLesson? get() = when (this) {
        BASIC, TIMELINE, TEXT -> AndroidTutorialLesson.BASIC
        VIDEO -> AndroidTutorialLesson.SPEED
        MOTION -> AndroidTutorialLesson.MOTION
        else -> null
    }
}

internal enum class AndroidTutorialStep(val instruction: Int) {
    SCRUB(R.string.tutorial_step_scrub), SPLIT(R.string.tutorial_step_split),
    TEXT(R.string.tutorial_step_text), SPEED(R.string.tutorial_step_speed),
    KEYS(R.string.tutorial_step_android_keys);
    fun acceptsScrub(time: Double, project: EditProject): Boolean {
        if (this != SCRUB || !time.isFinite()) return false
        var start = 0.0
        return project.clips.any { clip ->
            val end = start + clip.duration
            (time > start + 0.15 && time < end - 0.15).also { start = end }
        }
    }
    fun acceptsSave(project: EditProject): Boolean = when (this) {
        SCRUB -> false
        SPLIT -> project.clips.zipWithNext().any { (left, right) ->
            left.fileName == right.fileName && left.duration > 0.12 && right.duration > 0.12 &&
                abs(left.end - right.start) < 0.001
        }
        TEXT -> project.overlays.any { !it.sticker && it.text.isNotBlank() }
        SPEED -> project.clips.any { abs(it.speed - 1.0) > 0.001 }
        KEYS -> project.clips.any { clip ->
            val keys = clip.appearance.keys
            keys.map { it.sourceTime }.distinct().size >= 2 && keys.map { it.pose }.distinct().size >= 2
        }
    }
    fun highlights(tool: AndroidToolbarTool): Boolean = when (this) {
        SPLIT -> tool == AndroidToolbarTool.EDIT || tool == AndroidToolbarTool.SPLIT
        SPEED -> tool == AndroidToolbarTool.SPEED
        KEYS -> tool == AndroidToolbarTool.KEYFRAMES
        else -> false
    }
}

internal enum class AndroidTutorialLesson(val title: Int, val steps: List<AndroidTutorialStep>) {
    BASIC(R.string.tutorial_basic, listOf(AndroidTutorialStep.SCRUB, AndroidTutorialStep.SPLIT, AndroidTutorialStep.TEXT)),
    SPEED(R.string.tool_order_speed, listOf(AndroidTutorialStep.SPEED)),
    MOTION(R.string.tutorial_motion, listOf(AndroidTutorialStep.KEYS))
}

internal data class AndroidTutorialProgress(val lesson: AndroidTutorialLesson, val index: Int = 0) {
    val current get() = lesson.steps.getOrNull(index)
    val complete get() = current == null
    fun observeScrub(time: Double, project: EditProject) =
        if (current?.acceptsScrub(time, project) == true) copy(index = index + 1) else this
    fun observeSave(project: EditProject) =
        if (current?.acceptsSave(project) == true) copy(index = index + 1) else this
}

// UUID 전용 캐시 디렉터리에서만 실제 편집기를 실행한다.
internal class AndroidPracticeSandbox private constructor(
    val directory: File, val repository: ProjectRepository, val project: EditProject
) {
    fun close() { directory.deleteRecursively() }
    companion object {
        fun prepare(context: Context): AndroidPracticeSandbox {
            val directory = File(context.cacheDir, "FRAME-Tutorial-" + UUID.randomUUID())
            val repository = ProjectRepository(context, directory)
            val now = Instant.now().toString()
            try {
                val clips = listOf("sample_a.mp4", "sample_b.mp4").map { name ->
                    EditClip(fileName = name, end = 3.0, sourceDuration = 3.0)
                }
                val project = EditProject(name = context.getString(R.string.tutorial_practice), createdAt = now, clips = clips)
                clips.forEach { clip ->
                    val target = repository.assetFile(project, clip.fileName)
                    target.parentFile?.mkdirs()
                    context.assets.open("tutorial/" + clip.fileName).use { input ->
                        target.outputStream().use(input::copyTo)
                    }
                }
                repository.save(project)
                return AndroidPracticeSandbox(directory, repository, project)
            } catch (failure: Throwable) {
                directory.deleteRecursively()
                throw failure
            }
        }
    }
}

@Composable
internal fun AndroidTutorialWelcome(onDone: () -> Unit) {
    var page by remember { mutableIntStateOf(0) }
    val pages = listOf(
        R.string.tutorial_welcome to R.string.tutorial_intro_project,
        R.string.tutorial_basic to R.string.tutorial_intro_editor,
        R.string.tutorial_timeline to R.string.tutorial_help_timeline,
        R.string.tutorial_export to R.string.tutorial_help_export
    )
    AlertDialog(onDismissRequest = onDone, title = { Text(stringResource(pages[page].first)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                Text(stringResource(pages[page].second))
                LinearProgressIndicator(progress = { (page + 1f) / pages.size }, modifier = Modifier.fillMaxWidth())
                Text("${page + 1} / ${pages.size}", style = MaterialTheme.typography.labelMedium)
            }
        },
        confirmButton = { TextButton(onClick = { if (page == pages.lastIndex) onDone() else page++ }) {
            Text(stringResource(if (page == pages.lastIndex) R.string.tutorial_done else R.string.tutorial_next))
        } },
        dismissButton = { Row {
            TextButton(onClick = onDone) { Text(stringResource(R.string.tutorial_skip)) }
            if (page > 0) TextButton(onClick = { page-- }) { Text(stringResource(R.string.tutorial_previous)) }
        } })
}

@Composable
internal fun AndroidTutorialCenter(prefs: SharedPreferences, onClose: () -> Unit, onWelcome: () -> Unit,
                                   onSettings: () -> Unit, onPractice: (AndroidTutorialLesson) -> Unit) {
    var topic by remember { mutableStateOf<AndroidTutorialTopic?>(null) }
    val active = topic
    AlertDialog(onDismissRequest = { if (active == null) onClose() else topic = null },
        title = { Text(stringResource(active?.title ?: R.string.tutorial_title)) },
        text = {
            Column(Modifier.heightIn(max = 460.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                if (active != null) {
                    Text(stringResource(active.detail))
                    if (active == AndroidTutorialTopic.PREFERENCES) Text(stringResource(R.string.tutorial_preferences_android_detail))
                    active.lesson?.let { lesson ->
                        TextButton(onClick = { onPractice(lesson) }) { Text(stringResource(R.string.tutorial_practice)) }
                    }
                } else {
                    TextButton(onClick = onWelcome) { Text(stringResource(R.string.tutorial_welcome)) }
                    TextButton(onClick = onSettings) { Text(stringResource(R.string.tutorial_settings)) }
                    HorizontalDivider()
                    val completed = AndroidTutorialPreferences.ids(prefs, AndroidTutorialPreferences.COMPLETED)
                    val count = AndroidTutorialLesson.entries.count { it.name in completed }
                    Text(stringResource(R.string.tutorial_practice), style = MaterialTheme.typography.titleSmall)
                    LinearProgressIndicator(progress = { count.toFloat()/AndroidTutorialLesson.entries.size }, modifier=Modifier.fillMaxWidth())
                    Text("$count / ${AndroidTutorialLesson.entries.size}")
                    AndroidTutorialLesson.entries.firstOrNull { it.name !in completed }?.let { next ->
                        Button(onClick={onPractice(next)},modifier=Modifier.fillMaxWidth()) { Text(stringResource(next.title)) }
                    }
                    Text(stringResource(R.string.tutorial_practice_note), style = MaterialTheme.typography.bodySmall)
                    HorizontalDivider()
                    AndroidTutorialTopic.entries.chunked(2).forEach { items ->
                        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                            items.forEach { item ->
                                OutlinedCard(onClick={topic=item},modifier=Modifier.weight(1f)) {
                                    Column(Modifier.fillMaxWidth().padding(12.dp)) {
                                        Text(stringResource(item.title),style=MaterialTheme.typography.titleSmall)
                                        item.lesson?.let { lesson ->
                                            if(lesson.name in completed) Text(stringResource(R.string.tutorial_completed),style=MaterialTheme.typography.labelSmall)
                                        }
                                    }
                                }
                            }
                            if(items.size==1) Spacer(Modifier.weight(1f))
                        }
                    }
                }
            }
        }, confirmButton = { TextButton(onClick = { if (active == null) onClose() else topic = null }) {
            Text(stringResource(if (active == null) R.string.tutorial_close else R.string.tutorial_previous))
        } })
}

@Composable
internal fun AndroidTutorialSettings(prefs: SharedPreferences, onChanged: () -> Unit, onClose: () -> Unit) {
    var revision by remember { mutableIntStateOf(0) }
    var confirm by remember { mutableStateOf(false) }
    val options = listOf(
        AndroidTutorialPreferences.AUTO_INTRO to R.string.tutorial_auto_intro,
        AndroidTutorialPreferences.HOME to R.string.tutorial_home,
        AndroidTutorialPreferences.TIPS to R.string.tutorial_tips,
        AndroidTutorialPreferences.HIGHLIGHTS to R.string.tutorial_highlight
    )
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, title = { Text(stringResource(R.string.tutorial_reset)) },
        text = { Text(stringResource(R.string.tutorial_reset_note)) },
        confirmButton = { TextButton(onClick = { AndroidTutorialPreferences.reset(prefs); revision++; onChanged(); confirm = false }) {
            Text(stringResource(R.string.tutorial_reset))
        } }, dismissButton = { TextButton(onClick = { confirm = false }) { Text(stringResource(R.string.tutorial_close)) } })
    else AlertDialog(onDismissRequest = onClose, title = { Text(stringResource(R.string.tutorial_settings)) }, text = {
        Column(Modifier.verticalScroll(rememberScrollState())) {
            options.forEach { (key, label) ->
                val checked = remember(revision, key) { prefs.getBoolean(key, true) }
                Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(stringResource(label), Modifier.weight(1f))
                    Switch(checked = checked, onCheckedChange = { prefs.edit().putBoolean(key, it).apply(); revision++; onChanged() })
                }
            }
            TextButton(onClick = { confirm = true }) { Text(stringResource(R.string.tutorial_reset)) }
            Text(stringResource(R.string.tutorial_reset_note), style = MaterialTheme.typography.bodySmall)
        }
    }, confirmButton = { TextButton(onClick = onClose) { Text(stringResource(R.string.tutorial_done)) } })
}

@Composable
internal fun AndroidPracticeBanner(progress: AndroidTutorialProgress, canClose: Boolean, onClose: () -> Unit) {
    Surface(color = MaterialTheme.colorScheme.surfaceVariant) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(if (progress.complete) stringResource(R.string.tutorial_completed) else
                    stringResource(R.string.tutorial_step) + " ${progress.index + 1}/${progress.lesson.steps.size}",
                    style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
                LinearProgressIndicator(progress = { progress.index.toFloat()/progress.lesson.steps.size }, modifier=Modifier.fillMaxWidth())
                Text(stringResource(progress.current?.instruction ?: R.string.tutorial_practice_complete), style = MaterialTheme.typography.bodySmall)
            }
            TextButton(enabled = canClose, onClick = onClose) { Text(stringResource(R.string.tutorial_close)) }
        }
    }
}

@Composable
internal fun Modifier.tutorialHighlight(active: Boolean): Modifier = if (active) {
    border(2.dp, MaterialTheme.colorScheme.primary, RoundedCornerShape(8.dp))
} else this
