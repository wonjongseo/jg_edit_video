package com.jongseowon.frameeditor.data

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import com.jongseowon.frameeditor.model.EditClip
import com.jongseowon.frameeditor.model.EditProject
import com.jongseowon.frameeditor.model.TextOverlay
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.Instant
import java.util.UUID

class ProjectRepository(context: Context) {
    private val root = File(context.filesDir, "Projects").apply { mkdirs() }
    private val index = File(context.filesDir, "projects.json")

    data class History(val undo: List<List<EditClip>>, val redo: List<List<EditClip>>)

    fun projects(): List<EditProject> = runCatching {
        val array = JSONArray(index.readText())
        (0 until array.length()).map { decode(array.getJSONObject(it)) }.sortedByDescending { it.modifiedAt }
    }.getOrDefault(emptyList())

    fun mediaFile(project: EditProject, clip: EditClip) = File(File(root, project.id), clip.fileName)

    fun history(projectId: String): History = runCatching {
        val json = JSONObject(File(root, "history_$projectId.json").readText())
        History(readSnapshots(json.optJSONArray("undo")), readSnapshots(json.optJSONArray("redo")))
    }.getOrDefault(History(emptyList(), emptyList()))

    fun saveHistory(projectId: String, undo: List<List<EditClip>>, redo: List<List<EditClip>>) {
        val json = JSONObject().apply { put("undo", snapshots(undo.takeLast(50))); put("redo", snapshots(redo.takeLast(50))) }
        val destination = File(root, "history_$projectId.json")
        val temporary = File(root, "history_$projectId.tmp")
        temporary.writeText(json.toString())
        check(temporary.renameTo(destination) || temporary.copyTo(destination, overwrite = true).exists())
    }

    private fun snapshots(values: List<List<EditClip>>) = JSONArray().apply {
        values.forEach { clips -> put(JSONArray().apply { clips.forEach { put(encodeClip(it)) } }) }
    }

    private fun readSnapshots(values: JSONArray?): List<List<EditClip>> = values?.let { array ->
        (0 until array.length()).map { index ->
            val clips = array.getJSONArray(index)
            (0 until clips.length()).map { decodeClip(clips.getJSONObject(it)) }
        }
    } ?: emptyList()

    fun importProject(context: Context, uris: List<Uri>): EditProject {
        val id = UUID.randomUUID().toString().uppercase()
        val folder = File(root, id).apply { mkdirs() }
        try {
            val clips = uris.mapIndexedNotNull { position, uri ->
                val name = "clip_${position}_${UUID.randomUUID()}.${extension(context, uri)}"
                val destination = File(folder, name)
                context.contentResolver.openInputStream(uri)?.use { input -> destination.outputStream().use(input::copyTo) }
                    ?: error("선택한 파일을 열 수 없습니다.")
                val retriever = MediaMetadataRetriever()
                val duration = try {
                    retriever.setDataSource(destination.absolutePath)
                    (retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L) / 1000.0
                } finally { retriever.release() }
                if (duration <= 0) { destination.delete(); null }
                else EditClip(fileName = name, end = duration, sourceDuration = duration)
            }
            require(clips.isNotEmpty()) { "재생 가능한 영상을 선택해 주세요." }
            val now = Instant.now().toString()
            return EditProject(id = id, createdAt = now, modifiedAt = now, clips = clips).also(::save)
        } catch (error: Throwable) {
            folder.deleteRecursively()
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
        put("textOverlays", JSONArray().apply { project.overlays.forEach { item -> put(JSONObject().apply { put("id", item.id); put("text", item.text); put("x", item.x); put("y", item.y); put("color", item.color); put("fontSize", item.fontSize); put("start", item.start); put("end", item.end); put("style", item.style); put("font", item.font); put("alignment", item.alignment); put("animationIn", item.animationIn); put("animationOut", item.animationOut); put("animationLoop", item.animationLoop) }) } })
    }

    private fun encodeClip(clip: EditClip) = JSONObject().apply {
        put("id", clip.id); put("fileName", clip.fileName); put("start", clip.start); put("end", clip.end)
        put("speed", clip.speed); put("sourceDuration", clip.sourceDuration)
    }

    private fun decodeClip(clip: JSONObject) = EditClip(
        clip.getString("id"), clip.getString("fileName"), clip.getDouble("start"), clip.getDouble("end"),
        clip.optDouble("speed", 1.0), clip.getDouble("sourceDuration"),
    )

    private fun decode(json: JSONObject): EditProject {
        val clipsJson = json.getJSONArray("clips")
        val clips = (0 until clipsJson.length()).map { index -> decodeClip(clipsJson.getJSONObject(index)) }
        val overlays = json.optJSONArray("textOverlays")?.let { array -> (0 until array.length()).map { index -> val item = array.getJSONObject(index); TextOverlay(item.getString("id"), item.getString("text"), item.optDouble("x", 0.5).toFloat(), item.optDouble("y", 0.5).toFloat(), item.optLong("color", 0xFFFFFFFF), item.optDouble("fontSize", 24.0).toFloat(), item.optDouble("start", 0.0), item.optDouble("end", 3.0), item.optString("style", "default"), item.optString("font", "system"), item.optString("alignment", "center"), item.optString("animationIn", "none"), item.optString("animationOut", "none"), item.optString("animationLoop", "none")) } } ?: emptyList()
        return EditProject(json.getString("id"), json.optInt("schemaVersion", 1), json.getString("name"), json.getString("createdAt"), json.optString("modifiedAt", json.getString("createdAt")), clips, overlays)
    }
}
