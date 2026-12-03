package com.jongseowon.frameeditor.data

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import com.jongseowon.frameeditor.model.EditClip
import com.jongseowon.frameeditor.model.EditProject
import com.jongseowon.frameeditor.model.TextOverlay
import com.jongseowon.frameeditor.model.ProjectSnapshot
import com.jongseowon.frameeditor.model.TextKeyframe
import com.jongseowon.frameeditor.model.TextPose
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.Instant
import java.util.UUID

class ProjectRepository(context: Context) {
    private val root = File(context.filesDir, "Projects").apply { mkdirs() }
    private val index = File(context.filesDir, "projects.json")

    data class History(val undo: List<ProjectSnapshot>, val redo: List<ProjectSnapshot>)

    fun projects(): List<EditProject> = runCatching {
        val array = JSONArray(index.readText())
        (0 until array.length()).map { decode(array.getJSONObject(it)) }.sortedByDescending { it.modifiedAt }
    }.getOrDefault(emptyList())

    fun mediaFile(project: EditProject, clip: EditClip) = File(File(root, project.id), clip.fileName)

    fun history(projectId: String): History = runCatching {
        val json = JSONObject(File(root, "history_$projectId.json").readText())
        History(readSnapshots(json.optJSONArray("undo")), readSnapshots(json.optJSONArray("redo")))
    }.getOrDefault(History(emptyList(), emptyList()))

    fun saveHistory(projectId: String, undo: List<ProjectSnapshot>, redo: List<ProjectSnapshot>) {
        val json = JSONObject().apply { put("undo", snapshots(undo.takeLast(50))); put("redo", snapshots(redo.takeLast(50))) }
        val destination = File(root, "history_$projectId.json")
        val temporary = File(root, "history_$projectId.tmp")
        temporary.writeText(json.toString())
        check(temporary.renameTo(destination) || temporary.copyTo(destination, overwrite = true).exists())
    }

    private fun snapshots(values: List<ProjectSnapshot>) = JSONArray().apply {
        values.forEach { snapshot -> put(JSONObject().apply {
            put("clips", JSONArray().apply { snapshot.clips.forEach { put(encodeClip(it)) } })
            snapshot.overlays?.let { overlays -> put("textOverlays", JSONArray().apply { overlays.forEach { put(encodeOverlay(it)) } }) }
        }) }
    }

    private fun readSnapshots(values: JSONArray?): List<ProjectSnapshot> = values?.let { array ->
        (0 until array.length()).map { index ->
            val value = array.get(index)
            val clips = if (value is JSONArray) value else (value as JSONObject).getJSONArray("clips")
            val overlays = (value as? JSONObject)?.optJSONArray("textOverlays")?.let(::decodeOverlays)
            ProjectSnapshot((0 until clips.length()).map { decodeClip(clips.getJSONObject(it)) }, overlays)
        }
    } ?: emptyList()

    fun importProject(context: Context, uris: List<Uri>): EditProject {
        val id = UUID.randomUUID().toString().uppercase()
        val folder = File(root, id)
        try {
            val clips = importClips(context, id, uris)
            val now = Instant.now().toString()
            return EditProject(id = id, createdAt = now, modifiedAt = now, clips = clips).also(::save)
        } catch (error: Throwable) { folder.deleteRecursively(); throw error }
    }

    fun importClips(context: Context, projectId: String, uris: List<Uri>): List<EditClip> {
        val folder = File(root, projectId).apply { mkdirs() }
        val created = mutableListOf<File>()
        try {
            val clips = uris.map { uri ->
                val name = "clip_${UUID.randomUUID()}.${extension(context, uri)}"
                val destination = File(folder, name)
                created.add(destination)
                context.contentResolver.openInputStream(uri)?.use { input -> destination.outputStream().use(input::copyTo) }
                    ?: error("선택한 파일을 열 수 없습니다.")
                val retriever = MediaMetadataRetriever()
                val duration = try {
                    retriever.setDataSource(destination.absolutePath)
                    (retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L) / 1000.0
                } finally { retriever.release() }
                require(duration > 0) { "재생 가능한 영상을 선택해 주세요." }
                EditClip(fileName = name, end = duration, sourceDuration = duration)
            }
            require(clips.isNotEmpty()) { "재생 가능한 영상을 선택해 주세요." }
            return clips
        } catch (error: Throwable) {
            created.forEach { it.delete() }
            throw error
        }
    }

    @Synchronized fun save(project: EditProject) {
        val current = projects().filterNot { it.id == project.id }
        val updated = project.copy(modifiedAt = Instant.now().toString())
        val array = JSONArray().apply {
            (listOf(updated) + current).forEach { put(encode(it)) }
        }
        persist(array)
    }

    fun duplicate(project: EditProject): EditProject {
        val newId = UUID.randomUUID().toString().uppercase()
        val source = File(root, project.id)
        val destination = File(root, newId)
        source.copyRecursively(destination, overwrite = false)
        val now = Instant.now().toString()
        return project.copy(id = newId, name = "${project.name} 복사본", createdAt = now, modifiedAt = now).also(::save)
    }

    fun delete(project: EditProject) {
        File(root, project.id).deleteRecursively()
        val updated = projects().filterNot { it.id == project.id }
        val array = JSONArray().apply { updated.forEach { put(encode(it)) } }
        persist(array)
    }

    fun rename(project: EditProject, name: String) = save(project.copy(name = name.trim().ifBlank { "새 프로젝트" }))

    private fun persist(array: JSONArray) {
        val temporary = File(index.parentFile, "projects.json.tmp")
        temporary.writeText(array.toString())
        check(temporary.renameTo(index) || temporary.copyTo(index, overwrite = true).exists())
    }

    private fun extension(context: Context, uri: Uri): String =
        context.contentResolver.getType(uri)?.substringAfter('/')?.takeIf { it.matches(Regex("[A-Za-z0-9]+")) } ?: "mp4"

    private fun encode(project: EditProject) = JSONObject().apply {
        put("id", project.id); put("schemaVersion", project.schemaVersion); put("name", project.name)
        put("createdAt", project.createdAt); put("modifiedAt", project.modifiedAt)
        put("clips", JSONArray().apply { project.clips.forEach { put(encodeClip(it)) } })
        put("textOverlays", JSONArray().apply { project.overlays.forEach { put(encodeOverlay(it)) } })
    }

    private fun encodeClip(clip: EditClip) = JSONObject().apply {
        put("id", clip.id); put("fileName", clip.fileName); put("start", clip.start); put("end", clip.end)
        put("speed", clip.speed); put("sourceDuration", clip.sourceDuration)
    }

    private fun decodeClip(clip: JSONObject) = EditClip(
        clip.getString("id"), clip.getString("fileName"), clip.getDouble("start"), clip.getDouble("end"),
        clip.optDouble("speed", 1.0), clip.getDouble("sourceDuration"),
    )

    private fun encodeOverlay(item: TextOverlay) = JSONObject().apply {
        put("id", item.id); put("text", item.text); put("x", item.x); put("y", item.y)
        put("color", item.color); put("fontSize", item.fontSize); put("start", item.start); put("end", item.end)
        put("scale", item.scale)
        put("style", item.style); put("font", item.font); put("alignment", item.alignment)
        put("animationIn", item.animationIn); put("animationOut", item.animationOut); put("animationLoop", item.animationLoop)
        put("keyframes", JSONArray().apply { item.keyframes.forEach { key -> put(JSONObject().apply {
            put("time", key.time); put("x", key.pose.x); put("y", key.pose.y); put("scale", key.pose.scale)
            put("rotation", key.pose.rotation); put("opacity", key.pose.opacity)
        }) } })
    }

    private fun decodeOverlays(array: JSONArray) = (0 until array.length()).map { index ->
        val item = array.getJSONObject(index)
        val keys = item.optJSONArray("keyframes")?.let { values ->
            (0 until values.length()).map { i -> values.getJSONObject(i).let { key ->
                TextKeyframe(key.getDouble("time"), TextPose(key.optDouble("x", 0.5).toFloat(), key.optDouble("y", 0.5).toFloat(),
                    key.optDouble("scale", 1.0).toFloat(), key.optDouble("rotation", 0.0).toFloat(), key.optDouble("opacity", 1.0).toFloat()))
            } }
        } ?: emptyList()
        TextOverlay(item.getString("id"), item.getString("text"), item.optDouble("x", 0.5).toFloat(), item.optDouble("y", 0.5).toFloat(),
            item.optLong("color", 0xFFFFFFFF), item.optDouble("fontSize", 24.0).toFloat(), item.optDouble("start", 0.0),
            item.optDouble("end", 3.0), item.optString("style", "default"), item.optString("font", "system"),
            item.optString("alignment", "center"), item.optString("animationIn", "none"), item.optString("animationOut", "none"),
            item.optString("animationLoop", "none"), keys, item.optDouble("scale", 1.0).toFloat())
    }

    private fun decode(json: JSONObject): EditProject {
        val clipsJson = json.getJSONArray("clips")
        val clips = (0 until clipsJson.length()).map { index -> decodeClip(clipsJson.getJSONObject(index)) }
        val overlays = json.optJSONArray("textOverlays")?.let(::decodeOverlays) ?: emptyList()
        return EditProject(json.getString("id"), json.optInt("schemaVersion", 1), json.getString("name"), json.getString("createdAt"), json.optString("modifiedAt", json.getString("createdAt")), clips, overlays)
    }
}
