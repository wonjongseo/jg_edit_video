package com.jongseowon.frameeditor.data

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.util.AtomicFile
import com.jongseowon.frameeditor.model.AudioLayer
import com.jongseowon.frameeditor.model.EditClip
import com.jongseowon.frameeditor.model.EditProject
import com.jongseowon.frameeditor.model.TextOverlay
import com.jongseowon.frameeditor.model.ProjectSnapshot
import com.jongseowon.frameeditor.model.ProjectCanvasRatios
import com.jongseowon.frameeditor.model.TextKeyframe
import com.jongseowon.frameeditor.model.TextPose
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.Instant
import java.util.UUID

class ProjectRepository(context: Context, practiceDirectory: File? = null) {
    private val proxyRoot = File(practiceDirectory ?: context.cacheDir, "FRAME-Proxies").apply { mkdirs() }
    private val root = File(practiceDirectory ?: context.filesDir, "Projects").apply { mkdirs() }
    private val index = File(practiceDirectory ?: context.filesDir, "projects.json")

    data class History(val undo: List<ProjectSnapshot>, val redo: List<ProjectSnapshot>)

    // Never treat an unreadable existing index as an empty library when writing.
    private fun readIndex(): JSONArray {
        val atomic = AtomicFile(index)
        if (!index.exists() && !File(index.path + ".bak").exists() && !File(index.path + ".new").exists()) return JSONArray()
        return JSONArray(String(atomic.readFully(), Charsets.UTF_8))
    }

    @Synchronized fun projects(): List<EditProject> {
        val array = readIndex()
        return (0 until array.length()).map { decode(array.getJSONObject(it)) }.sortedByDescending { it.modifiedAt }
    }

    fun mediaFile(project: EditProject, clip: EditClip) = assetFile(project, clip.fileName)

    private val ratioCache = android.util.LruCache<String, Double>(32)
    fun canvasSize(project: EditProject, shortSide: Int): androidx.media3.common.util.Size {
        ProjectCanvasRatios.choices[project.canvasRatio]?.let { ratio ->
            val (w,h)=ProjectCanvasRatios.dimensions(shortSide,ratio)
            return androidx.media3.common.util.Size(w,h)
        }
        val first = mediaFile(project, project.clips.first())
        val key = "${first.absolutePath}|${first.lastModified()}"
        val ratio = ratioCache.get(key) ?: run {
            if (project.clips.first().isImage) {
                val options = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
                android.graphics.BitmapFactory.decodeFile(first.absolutePath, options)
                val orientation = runCatching { android.media.ExifInterface(first.absolutePath).getAttributeInt(android.media.ExifInterface.TAG_ORIENTATION, 1) }.getOrDefault(1)
                val value = if (orientation in 5..8) options.outHeight.toDouble() / options.outWidth.coerceAtLeast(1)
                    else options.outWidth.toDouble() / options.outHeight.coerceAtLeast(1)
                value.coerceIn(.25,4.0).also { ratioCache.put(key, it) }
            } else {
            val retriever = MediaMetadataRetriever()
            val value = try {
                retriever.setDataSource(first.absolutePath)
                val w = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 16
                val h = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 9
                val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
                if (rotation % 180 == 90) h.toDouble() / w.coerceAtLeast(1) else w.toDouble() / h.coerceAtLeast(1)
            } finally { retriever.release() }
            value.coerceIn(.25, 4.0).also { ratioCache.put(key, it) }
            }
        }
        fun even(value: Double) = ((value / 2).toInt().coerceAtLeast(1) * 2).coerceAtMost(7680)
        return if (ratio >= 1.0) androidx.media3.common.util.Size(even(shortSide * ratio), even(shortSide.toDouble()))
        else androidx.media3.common.util.Size(even(shortSide.toDouble()), even(shortSide / ratio))
    }

    fun proxyFile(project: EditProject, clip: EditClip): File {
        val source = mediaFile(project, clip)
        return File(proxyRoot, "proxy_${project.id}_${source.name}_${source.length()}_${source.lastModified()}.mp4")
    }
    fun previewFile(project: EditProject, clip: EditClip): File {
        val proxy = proxyFile(project, clip)
        return if (clip.fileName in project.proxySources && proxy.isFile && proxy.length() > 0) proxy else mediaFile(project, clip)
    }
    fun cleanProxyCache(exclude: File) {
        val files = proxyRoot.listFiles()?.filter { it.isFile && it != exclude }?.sortedBy { it.lastModified() }.orEmpty()
        var bytes = files.sumOf { it.length() } + exclude.length()
        for (file in files) if (bytes > 1_073_741_824L) { val length = file.length(); if (file.delete()) bytes -= length }
    }

    fun assetFile(project: EditProject, name: String): File {
        require(File(name).name == name && name != "." && name != "..")
        return File(File(root, project.id), name)
    }

    fun importAsset(context: Context, project: EditProject, uri: Uri): File {
        val folder = File(root, project.id).apply { mkdirs() }
        val file = File(folder, "asset_${UUID.randomUUID()}.${extension(context, uri)}")
        try {
            context.contentResolver.openInputStream(uri)?.use { input -> file.outputStream().use(input::copyTo) } ?: error("파일을 열 수 없습니다.")
            require(file.length() > 0)
            return file
        } catch (error: Throwable) { file.delete(); throw error }
    }

    fun audioAsset(project: EditProject, file: File, start: Double): AudioLayer {
        val retriever = MediaMetadataRetriever()
        val duration = try { retriever.setDataSource(file.absolutePath); (retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L) / 1000.0 } finally { retriever.release() }
        require(duration > 0 && start < project.duration) { "재생 가능한 오디오가 아닙니다." }
        return AudioLayer(fileName = file.name, name = file.name, sourceDuration = duration, sourceEnd = minOf(duration, project.duration - start), start = start)
    }

    fun recordingFile(project: EditProject): File = File(File(root, project.id).apply { mkdirs() }, "recording_${UUID.randomUUID()}.m4a")

    fun history(projectId: String): History = runCatching {
        val json = JSONObject(File(root, "history_$projectId.json").readText())
        History(readSnapshots(json.optJSONArray("undo")), readSnapshots(json.optJSONArray("redo")))
    }.getOrDefault(History(emptyList(), emptyList()))

    fun saveHistory(projectId: String, undo: List<ProjectSnapshot>, redo: List<ProjectSnapshot>) {
        val json = JSONObject().apply { put("undo", snapshots(undo.takeLast(50))); put("redo", snapshots(redo.takeLast(50))) }
        val destination = File(root, "history_$projectId.json")
        writeAtomic(destination, json.toString())
    }

    private fun snapshots(values: List<ProjectSnapshot>) = JSONArray().apply {
        values.forEach { snapshot -> put(JSONObject().apply {
            put("clips", JSONArray().apply { snapshot.clips.forEach { put(encodeClip(it)) } })
            snapshot.overlays?.let { overlays -> put("textOverlays", JSONArray().apply { overlays.forEach { put(encodeOverlay(it)) } }) }
            snapshot.audio?.let { put("audio", EditorFeatureCodec.audio(it)) }
            snapshot.videoLayers?.let { put("videoLayers", EditorFeatureCodec.videos(it, ::encodeClip)) }
            snapshot.exportOptions?.let { put("exportOptions", EditorFeatureCodec.export(it)) }
            snapshot.canvasRatio?.let { put("canvasRatio",it) }
        }) }
    }

    private fun readSnapshots(values: JSONArray?): List<ProjectSnapshot> = values?.let { array ->
        (0 until array.length()).map { index ->
            val value = array.get(index)
            val clips = if (value is JSONArray) value else (value as JSONObject).getJSONArray("clips")
            val overlays = (value as? JSONObject)?.optJSONArray("textOverlays")?.let(::decodeOverlays)
            ProjectSnapshot((0 until clips.length()).map { decodeClip(clips.getJSONObject(it)) }, overlays,
                (value as? JSONObject)?.optJSONArray("audio")?.let(EditorFeatureCodec::audio),
                (value as? JSONObject)?.optJSONArray("videoLayers")?.let { EditorFeatureCodec.videos(it, ::decodeClip) },
                (value as? JSONObject)?.optJSONObject("exportOptions")?.let(EditorFeatureCodec::export),
                (value as? JSONObject)?.takeIf { it.has("canvasRatio") }?.optString("canvasRatio")?.let(ProjectCanvasRatios::normalized))
        }
    } ?: emptyList()

    fun importProject(context: Context, uris: List<Uri>, canvasRatio: String = "source"): EditProject {
        val id = UUID.randomUUID().toString().uppercase()
        val folder = File(root, id)
        try {
            val clips = importClips(context, id, uris)
            val now = Instant.now().toString()
            return EditProject(id = id, createdAt = now, modifiedAt = now, clips = clips, canvasRatio = ProjectCanvasRatios.normalized(canvasRatio)).also(::save)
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
                if (context.contentResolver.getType(uri)?.startsWith("image/") == true) {
                    val info = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    android.graphics.BitmapFactory.decodeFile(destination.absolutePath, info)
                    require(info.outWidth > 0 && info.outHeight > 0 && info.outMimeType != "image/gif") { "사진은 정적 이미지 파일을 선택해 주세요. GIF는 스티커에서 추가할 수 있습니다." }
                    return@map EditClip(fileName = name, end = 3.0, sourceDuration = 3.0, isImage = true)
                }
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
        val current = readIndex()
        val updated = project.copy(modifiedAt = Instant.now().toString())
        val array = JSONArray().put(encode(updated))
        for (i in 0 until current.length()) {
            val entry = current.getJSONObject(i)
            // Preserve unrelated raw objects, including fields from newer app versions.
            if (entry.getString("id") != project.id) array.put(entry)
        }
        persist(array)
    }

    fun duplicate(project: EditProject): EditProject {
        val newId = UUID.randomUUID().toString().uppercase()
        val source = File(root, project.id)
        val destination = File(root, newId)
        try {
            check(source.copyRecursively(destination, overwrite = false))
            val now = Instant.now().toString()
            return project.copy(id = newId, name = "${project.name} 복사본", createdAt = now, modifiedAt = now).also(::save)
        } catch (e: Throwable) {
            destination.deleteRecursively()
            throw e
        }
    }

    @Synchronized fun delete(project: EditProject) {
        val current = readIndex()
        val array = JSONArray()
        for (i in 0 until current.length()) {
            val entry = current.getJSONObject(i)
            if (entry.getString("id") != project.id) array.put(entry)
        }
        // Publish metadata first; a failed index write must not destroy media.
        persist(array)
        File(root, project.id).deleteRecursively()
        File(root, "history_${project.id}.json").delete()
    }

    fun rename(project: EditProject, name: String) = save(project.copy(name = name.trim().ifBlank { "새 프로젝트" }))

    private fun writeAtomic(destination: File, content: String) {
        val atomic = AtomicFile(destination)
        val stream = atomic.startWrite()
        try {
            stream.write(content.toByteArray(Charsets.UTF_8))
            atomic.finishWrite(stream)
        } catch (e: Throwable) {
            atomic.failWrite(stream)
            throw e
        }
    }

    private fun persist(array: JSONArray) {
        writeAtomic(index, array.toString())
    }

    private fun extension(context: Context, uri: Uri): String =
        context.contentResolver.getType(uri)?.substringAfter('/')?.takeIf { it.matches(Regex("[A-Za-z0-9]+")) } ?: "mp4"

    private fun encode(project: EditProject) = JSONObject().apply {
        put("id", project.id); put("schemaVersion", project.schemaVersion); put("name", project.name)
        put("createdAt", project.createdAt); put("modifiedAt", project.modifiedAt)
        put("clips", JSONArray().apply { project.clips.forEach { put(encodeClip(it)) } })
        put("textOverlays", JSONArray().apply { project.overlays.forEach { put(encodeOverlay(it)) } })
        put("audio", EditorFeatureCodec.audio(project.audio))
        put("videoLayers", EditorFeatureCodec.videos(project.videoLayers, ::encodeClip))
        put("exportOptions", EditorFeatureCodec.export(project.exportOptions))
        put("proxySources", JSONArray(project.proxySources.toList()))
        put("canvasRatio",project.canvasRatio)
    }

    private fun encodeClip(clip: EditClip) = JSONObject().apply {
        put("id", clip.id); put("fileName", clip.fileName); put("start", clip.start); put("end", clip.end)
        put("speed", clip.speed); put("sourceDuration", clip.sourceDuration)
        put("appearance", EditorFeatureCodec.appearance(clip.appearance)); put("isImage", clip.isImage)
        clip.derivedEditLabel?.let { put("derivedEditLabel", it) }
    }

    private fun decodeClip(clip: JSONObject) = EditClip(
        clip.getString("id"), clip.getString("fileName"), clip.getDouble("start"), clip.getDouble("end"),
        clip.optDouble("speed", 1.0), clip.getDouble("sourceDuration"), EditorFeatureCodec.appearance(clip.optJSONObject("appearance")), clip.optBoolean("isImage"),
        if (clip.has("derivedEditLabel") && !clip.isNull("derivedEditLabel")) clip.getString("derivedEditLabel") else null,
    )

    private fun encodeOverlay(item: TextOverlay) = JSONObject().apply {
        put("id", item.id); put("text", item.text); put("x", item.x); put("y", item.y)
        put("color", item.color); put("fontSize", item.fontSize); put("start", item.start); put("end", item.end)
        put("scale", item.scale); put("sticker", item.sticker); item.imageFile?.let { put("imageFile", it) }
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
            item.optString("animationLoop", "none"), keys, item.optDouble("scale", 1.0).toFloat(), item.optString("imageFile").takeIf { it.isNotBlank() }, item.optBoolean("sticker", item.optString("imageFile").isNotBlank()))
    }

    private fun decode(json: JSONObject): EditProject {
        val clipsJson = json.getJSONArray("clips")
        val clips = (0 until clipsJson.length()).map { index -> decodeClip(clipsJson.getJSONObject(index)) }
        val overlays = json.optJSONArray("textOverlays")?.let(::decodeOverlays) ?: emptyList()
        return EditProject(json.getString("id"), json.optInt("schemaVersion", 1), json.getString("name"), json.getString("createdAt"), json.optString("modifiedAt", json.getString("createdAt")), clips, overlays,
            json.optJSONArray("audio")?.let(EditorFeatureCodec::audio) ?: emptyList(),
            json.optJSONArray("videoLayers")?.let { EditorFeatureCodec.videos(it, ::decodeClip) } ?: emptyList(),
            json.optJSONObject("exportOptions")?.let(EditorFeatureCodec::export) ?: com.jongseowon.frameeditor.model.ExportOptions(),
            json.optJSONArray("proxySources")?.let { array -> (0 until array.length()).map { array.getString(it) }.toSet() } ?: emptySet(),
            ProjectCanvasRatios.normalized(json.optString("canvasRatio","source")))
    }
}
