package com.jongseowon.frameeditor

import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.DragHandle
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.KeyboardArrowUp
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs

// 기존 Android의 실제 도구 행만 등록한다. 사용자가 보던 동작과 탭 라우팅은 변경하지 않는다.
internal enum class AndroidToolbarTool(val titleRes: Int) {
    EDIT(R.string.tool_order_edit), SPEED(R.string.tool_order_speed), ADD(R.string.tool_order_add),
    EFFECTS(R.string.tool_order_effects), VOLUME(R.string.tool_order_volume), ANIMATION(R.string.tool_order_animation),
    TRANSITION(R.string.tool_order_transition), MASK(R.string.tool_order_mask), PAN_ZOOM(R.string.tool_order_pan_zoom),
    KEYFRAMES(R.string.tool_order_keyframes), REVERSE(R.string.tool_order_reverse), AUDIO(R.string.tool_order_audio),
    STICKER(R.string.tool_order_sticker), PIP(R.string.tool_order_pip), SMART(R.string.tool_order_smart),
    PROXY(R.string.tool_order_proxy), CAPTIONS(R.string.tool_order_captions), TRANSLATION(R.string.tool_order_translation),
    TRIM_START(R.string.tool_order_trim_start), SPLIT(R.string.tool_order_split), TRIM_END(R.string.tool_order_trim_end),
    DUPLICATE(R.string.tool_order_duplicate), DELETE(R.string.tool_order_delete), INPUT(R.string.tool_order_input),
    STYLE(R.string.tool_order_style), COLOR(R.string.tool_order_color), FONT(R.string.tool_order_font),
    ALIGNMENT(R.string.tool_order_alignment), TIME(R.string.tool_order_time), ADJUST(R.string.tool_order_adjust),
    TEXT_BACKGROUND(R.string.frame_text_background), TEXT_SPACING(R.string.frame_text_spacing), TEXT_OUTLINE(R.string.frame_text_outline),
    TEXT_SHADOW(R.string.frame_text_shadow), TEXT_BOX(R.string.frame_text_box), TEXT_ADVANCED(R.string.frame_text_advanced),
    VIDEO_ROTATE(R.string.frame_video_rotate), VIDEO_POSITION(R.string.frame_video_position), VIDEO_SCALE(R.string.frame_video_scale), MORE(R.string.frame_audio_actions),
    CANVAS(R.string.parity_canvas), FIT_SIZE(R.string.parity_size), TEXT(R.string.parity_ui_text), FILTER(R.string.parity_ui_filter), MOSAIC(R.string.parity_ui_mosaic), DRAWING(R.string.parity_completion_drawing), CAPTURE(R.string.parity_completion_capture), MULTICAM(R.string.advanced_multicam), FREEZE(R.string.parity_completion_freeze)
}

internal enum class AndroidToolOrderGroup(val titleRes: Int, val defaults: List<AndroidToolbarTool>) {
    GLOBAL(R.string.tool_order_group_global, listOf(AndroidToolbarTool.EDIT, AndroidToolbarTool.AUDIO, AndroidToolbarTool.TEXT, AndroidToolbarTool.STICKER, AndroidToolbarTool.PIP, AndroidToolbarTool.EFFECTS, AndroidToolbarTool.FILTER, AndroidToolbarTool.CANVAS, AndroidToolbarTool.ADD, AndroidToolbarTool.CAPTURE, AndroidToolbarTool.DRAWING, AndroidToolbarTool.SPEED, AndroidToolbarTool.MOSAIC, AndroidToolbarTool.VOLUME, AndroidToolbarTool.ANIMATION, AndroidToolbarTool.TRANSITION, AndroidToolbarTool.MASK, AndroidToolbarTool.PAN_ZOOM, AndroidToolbarTool.KEYFRAMES, AndroidToolbarTool.REVERSE, AndroidToolbarTool.SMART, AndroidToolbarTool.PROXY, AndroidToolbarTool.CAPTIONS, AndroidToolbarTool.TRANSLATION, AndroidToolbarTool.FIT_SIZE, AndroidToolbarTool.MULTICAM, AndroidToolbarTool.FREEZE)),
    VIDEO(R.string.tool_order_group_video, listOf(AndroidToolbarTool.SPLIT,AndroidToolbarTool.SPEED,AndroidToolbarTool.VIDEO_ROTATE,AndroidToolbarTool.VIDEO_SCALE,AndroidToolbarTool.VIDEO_POSITION,AndroidToolbarTool.ANIMATION,AndroidToolbarTool.MASK,AndroidToolbarTool.DUPLICATE,AndroidToolbarTool.MORE,AndroidToolbarTool.DELETE)),
    TEXT(R.string.tool_order_group_text, listOf(AndroidToolbarTool.INPUT, AndroidToolbarTool.STYLE, AndroidToolbarTool.FONT, AndroidToolbarTool.COLOR, AndroidToolbarTool.TEXT_BACKGROUND, AndroidToolbarTool.TEXT_SPACING, AndroidToolbarTool.TEXT_OUTLINE, AndroidToolbarTool.TEXT_SHADOW, AndroidToolbarTool.TEXT_BOX, AndroidToolbarTool.TEXT_ADVANCED, AndroidToolbarTool.ANIMATION)),
    STICKER(R.string.tool_order_group_sticker, listOf(AndroidToolbarTool.ADJUST, AndroidToolbarTool.ANIMATION, AndroidToolbarTool.KEYFRAMES, AndroidToolbarTool.TIME))
}

internal data class AndroidToolOrder(private val saved: Map<String, List<String>> = emptyMap()) {
    private val resolved = AndroidToolOrderGroup.entries.associateWith { group ->
        normalize(saved[group.name].orEmpty(), group.defaults)
    }

    fun items(group: AndroidToolOrderGroup): List<AndroidToolbarTool> = resolved.getValue(group)

    fun replacing(group: AndroidToolOrderGroup, items: List<AndroidToolbarTool>?): AndroidToolOrder =
        AndroidToolOrder(if (items == null) saved - group.name else saved + (group.name to normalize(items.map { it.name }, group.defaults).map { it.name }))

    fun encode(): String = JSONObject().apply {
        saved.forEach { (key, values) -> put(key, JSONArray(values)) }
    }.toString()

    companion object {
        const val PREFERENCE_KEY = "editor.tools.customOrder.v1"
        fun normalize(stored: List<String>, defaults: List<AndroidToolbarTool>): List<AndroidToolbarTool> {
            val byID = defaults.associateBy { it.name }
            val migrated = if (AndroidToolbarTool.TEXT_BOX in defaults) stored.map { id -> when(id) {
                "ALIGNMENT" -> AndroidToolbarTool.TEXT_BOX.name
                "KEYFRAMES", "TIME" -> AndroidToolbarTool.TEXT_ADVANCED.name
                else -> id
            } } else stored
            return (migrated.mapNotNull(byID::get) + defaults).distinct()
        }
        fun decode(value: String?): AndroidToolOrder = runCatching {
            val obj = JSONObject(value.orEmpty())
            AndroidToolOrder(obj.keys().asSequence().associateWith { key ->
                val array = obj.optJSONArray(key)
                if (array == null) emptyList() else (0 until array.length()).mapNotNull { array.optString(it).takeIf(String::isNotBlank) }
            })
        }.getOrDefault(AndroidToolOrder())
    }
}

@Composable
internal fun AndroidToolOrderDialog(order: AndroidToolOrder, onChange: (AndroidToolOrder) -> Unit, onClose: () -> Unit) {
    var group by remember { mutableStateOf<AndroidToolOrderGroup?>(null) }
    var draft by remember { mutableStateOf(order) }
    val active = group
    fun store(next: AndroidToolOrder) { draft = next; onChange(next) }
    AndroidEditorWorkspace(
        onDismissRequest = { if (active == null) onClose() else group = null },
        title = { Text(stringResource(active?.titleRes ?: R.string.tool_order_title)) },
        text = {
            if (active == null) {
                Column(Modifier.verticalScroll(rememberScrollState())) {
                    AndroidToolOrderGroup.entries.forEach { item ->
                        TextButton(onClick = { group = item }, modifier = Modifier.fillMaxWidth()) { Text(stringResource(item.titleRes)) }
                    }
                    TextButton(onClick = { store(AndroidToolOrder()) }) { Text(stringResource(R.string.tool_order_reset_all)) }
                }
            } else {
                key(active) {
                    val scroll = rememberScrollState()
                    val scope = rememberCoroutineScope()
                    val rowPixels = with(LocalDensity.current) { 52.dp.toPx() }
                    var viewport by remember { mutableIntStateOf(0) }
                    val moveItem = rememberUpdatedState<(AndroidToolbarTool, Int) -> Boolean>({ item, delta ->
                        val items = draft.items(active).toMutableList()
                        val from = items.indexOf(item)
                        val to = from + delta
                        if (from < 0 || to !in items.indices) false
                        else {
                            items.add(to, items.removeAt(from))
                            store(draft.replacing(active, items))
                            val top = (to * rowPixels).toInt()
                            val bottom = top + rowPixels.toInt()
                            val target = when {
                                top < scroll.value -> top
                                bottom > scroll.value + viewport -> bottom - viewport
                                else -> scroll.value
                            }
                            if (viewport > 0 && target != scroll.value) scope.launch { scroll.scrollTo(target.coerceIn(0, scroll.maxValue)) }
                            true
                        }
                    })
                    val items = draft.items(active)
                    Column(Modifier.fillMaxSize()) {
                        Text(stringResource(R.string.tool_order_hint), style = MaterialTheme.typography.bodySmall)
                        Column(Modifier.weight(1f).fillMaxWidth().onSizeChanged { viewport = it.height }.verticalScroll(scroll)) {
                            items.forEachIndexed { index, item ->
                                key(item) {
                                    Row(Modifier.fillMaxWidth().height(52.dp), verticalAlignment = Alignment.CenterVertically) {
                                        Text(stringResource(item.titleRes), modifier = Modifier.weight(1f))
                                        IconButton(enabled = index > 0, onClick = { moveItem.value(item, -1) }, modifier = Modifier.size(40.dp)) {
                                            Icon(Icons.Rounded.KeyboardArrowUp, stringResource(R.string.tool_order_move_up))
                                        }
                                        IconButton(enabled = index < items.lastIndex, onClick = { moveItem.value(item, 1) }, modifier = Modifier.size(40.dp)) {
                                            Icon(Icons.Rounded.KeyboardArrowDown, stringResource(R.string.tool_order_move_down))
                                        }
                                        Box(Modifier.size(44.dp).pointerInput(active, item, rowPixels) {
                                            var distance = 0f
                                            detectDragGestures(onDragStart = { distance = 0f }, onDragEnd = { distance = 0f }, onDragCancel = { distance = 0f }) { change, amount ->
                                                change.consume()
                                                distance += amount.y
                                                while (abs(distance) >= rowPixels) {
                                                    val delta = if (distance > 0) 1 else -1
                                                    if (!moveItem.value(item, delta)) { distance = 0f; break }
                                                    distance -= delta * rowPixels
                                                }
                                            }
                                        }, contentAlignment = Alignment.Center) {
                                            Icon(Icons.Rounded.DragHandle, contentDescription = null)
                                        }
                                    }
                                }
                            }
                        }
                        TextButton(onClick = { store(draft.replacing(active, null)) }) { Text(stringResource(R.string.tool_order_reset)) }
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = { if (active == null) onClose() else group = null }) { Text(stringResource(R.string.tool_order_done)) } }
    )
}
