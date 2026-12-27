package com.jongseowon.frameeditor.data

import com.jongseowon.frameeditor.R

import android.content.Context
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.util.AtomicFile
import com.jongseowon.frameeditor.model.AudioLayer
import com.jongseowon.frameeditor.model.ClipSpeedCurve
import com.jongseowon.frameeditor.model.SpeedPoint
import com.jongseowon.frameeditor.model.MulticamGroup
import com.jongseowon.frameeditor.model.MulticamAngle
import com.jongseowon.frameeditor.model.MulticamCut
import com.jongseowon.frameeditor.model.EditClip
import com.jongseowon.frameeditor.model.EditProject
import com.jongseowon.frameeditor.model.TextOverlay
import com.jongseowon.frameeditor.model.TextDesign
import com.jongseowon.frameeditor.model.TextPosition
import com.jongseowon.frameeditor.model.TimelineTracks
import com.jongseowon.frameeditor.model.TrackState
import com.jongseowon.frameeditor.model.CompoundGroup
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
    private val appContext=context.applicationContext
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

    private val audioPresence=android.util.LruCache<String,Boolean>(64)
    fun containsAudio(project:EditProject,clip:EditClip):Boolean{
        if(clip.isImage)return false
        val file=mediaFile(project,clip);val key=file.absolutePath+"|"+file.length()+"|"+file.lastModified()
        audioPresence.get(key)?.let{return it}
        val extractor=android.media.MediaExtractor()
        return try{
            extractor.setDataSource(file.absolutePath)
            val found=(0 until extractor.trackCount).any{extractor.getTrackFormat(it).getString(android.media.MediaFormat.KEY_MIME)?.startsWith("audio/")==true}
            audioPresence.put(key,found);found
        }finally{extractor.release()}
    }

    private val ratioCache = android.util.LruCache<String, Double>(32)
    fun canvasSize(project: EditProject, shortSide: Int): androidx.media3.common.util.Size {
        ProjectCanvasRatios.value(project.canvasRatio)?.let { ratio ->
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
    fun cleanProxyCache(exclude: File)=cleanProxyCache(setOf(exclude))
    fun cleanProxyCache(protected:Set<File>) {
        val files = proxyRoot.listFiles()?.filter { it.isFile && it !in protected }?.sortedBy { it.lastModified() }.orEmpty()
        var bytes = files.sumOf { it.length() } + protected.sumOf{it.length()}
        for (file in files) if (bytes > 1_073_741_824L) { val length = file.length(); if (file.delete()) bytes -= length }
    }

    fun assetFile(project: EditProject, name: String): File {
        require(validBackupName(name))
        require(validBackupName(project.id))
        return File(File(root, project.id), name)
    }

    fun importAsset(context: Context, project: EditProject, uri: Uri): File {
        val folder = File(root, project.id).apply { mkdirs() }
        val file = File(folder, "asset_${UUID.randomUUID()}.${extension(context, uri)}")
        try {
            context.contentResolver.openInputStream(uri)?.use { input -> file.outputStream().use(input::copyTo) } ?: error(context.getString(R.string.l10n_open_file))
            require(file.length() > 0)
            return file
        } catch (error: Throwable) { file.delete(); throw error }
    }

    fun audioAsset(project: EditProject, file: File, start: Double): AudioLayer {
        val retriever = MediaMetadataRetriever()
        val duration = try { retriever.setDataSource(file.absolutePath); require(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes") { "The selected file has no audio track." }; (retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L) / 1000.0 } finally { retriever.release() }
        require(duration > 0 && start < project.duration) { appContext.getString(R.string.l10n_audio_invalid) }
        return AudioLayer(fileName = file.name, name = file.name, sourceDuration = duration, sourceEnd = minOf(duration, project.duration - start), start = start)
    }

    fun recordingFile(project: EditProject): File = File(File(root, project.id).apply { mkdirs() }, "recording_${UUID.randomUUID()}.m4a")

    private fun historyFile(projectId: String) = File(root, "history_$projectId.json")

    private fun decodeHistory(json: JSONObject): History {
        val undo = json.getJSONArray("undo")
        val redo = json.getJSONArray("redo")
        require(undo.length() <= 50 && redo.length() <= 50)
        return History(readSnapshots(undo), readSnapshots(redo))
    }

    private fun readHistory(projectId: String): History {
        val file = historyFile(projectId)
        if (!file.exists() && !File(file.path + ".bak").exists() && !File(file.path + ".new").exists()) {
            return History(emptyList(), emptyList())
        }
        return decodeHistory(JSONObject(String(AtomicFile(file).readFully(), Charsets.UTF_8)))
    }

    fun history(projectId: String): History =
        runCatching { readHistory(projectId) }.getOrDefault(History(emptyList(), emptyList()))

    private fun encodeHistory(history: History) = JSONObject()
        .put("undo", snapshots(history.undo.takeLast(50)))
        .put("redo", snapshots(history.redo.takeLast(50)))

    fun saveHistory(projectId: String, undo: List<ProjectSnapshot>, redo: List<ProjectSnapshot>) {
        writeAtomic(historyFile(projectId), encodeHistory(History(undo, redo)).toString())
    }

    private fun snapshots(values: List<ProjectSnapshot>) = JSONArray().apply {
        values.forEach { snapshot -> put(JSONObject().apply {
            put("clips", JSONArray().apply { snapshot.clips.forEach { put(encodeClip(it)) } })
            snapshot.overlays?.let { overlays -> put("textOverlays", JSONArray().apply { overlays.forEach { put(encodeOverlay(it)) } }) }
            snapshot.audio?.let { put("audio", EditorFeatureCodec.audio(it)) }
            snapshot.videoLayers?.let { put("videoLayers", EditorFeatureCodec.videos(it, ::encodeClip)) }
            snapshot.exportOptions?.let { put("exportOptions", EditorFeatureCodec.export(it)) }
            snapshot.canvasRatio?.let { put("canvasRatio",it) }
            snapshot.multicamGroups?.let { put("multicamGroups",encodeMulticam(it)) }
            snapshot.defaultTextPosition?.let{put("defaultTextPosition",JSONObject().put("x",it.x).put("y",it.y))}
            snapshot.recentTemplateId?.let{put("recentTemplateId",it)}
            snapshot.tracks?.let{put("tracks",encodeTracks(it))}
            snapshot.compoundGroups?.let{put("compoundGroups",encodeCompounds(it))}
            snapshot.proxySources?.let{put("proxySources",JSONArray(it.toList()))}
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
                (value as? JSONObject)?.takeIf { it.has("canvasRatio") }?.optString("canvasRatio")?.let(ProjectCanvasRatios::normalized),
                (value as? JSONObject)?.optJSONArray("multicamGroups")?.let(::decodeMulticam),
                (value as? JSONObject)?.optJSONObject("defaultTextPosition")?.let(::decodeTextPosition),
                (value as? JSONObject)?.takeIf{it.has("recentTemplateId")}?.optString("recentTemplateId"),
                (value as? JSONObject)?.optJSONObject("tracks")?.let(::decodeTracks),
                (value as? JSONObject)?.optJSONArray("proxySources")?.let{a->(0 until a.length()).map{a.getString(it)}.toSet()},
                (value as? JSONObject)?.optJSONArray("compoundGroups")?.let(::decodeCompounds))
        }
    } ?: emptyList()

    fun importProject(context: Context, uris: List<Uri>, canvasRatio: String = "source"): EditProject {
        val id = UUID.randomUUID().toString().uppercase()
        val folder = File(root, id)
        try {
            val clips = importClips(context, id, uris)
            val now = Instant.now().toString()
            return EditProject(id = id, name=context.getString(R.string.l10n_new_project), createdAt = now, modifiedAt = now, clips = clips, canvasRatio = ProjectCanvasRatios.normalized(canvasRatio)).also(::save)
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
                    ?: error(context.getString(R.string.l10n_open_selected))
                if (context.contentResolver.getType(uri)?.startsWith("image/") == true) {
                    val info = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    android.graphics.BitmapFactory.decodeFile(destination.absolutePath, info)
                    require(info.outWidth > 0 && info.outHeight > 0 && info.outMimeType != "image/gif") { context.getString(R.string.l10n_static_image) }
                    return@map EditClip(fileName = name, end = 3.0, sourceDuration = 3.0, isImage = true)
                }
                val retriever = MediaMetadataRetriever()
                val duration = try {
                    retriever.setDataSource(destination.absolutePath)
                    require(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) == "yes") { "The selected file has no video track." }
                    (retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L) / 1000.0
                } finally { retriever.release() }
                require(duration > 0) { context.getString(R.string.l10n_valid_video) }
                EditClip(fileName = name, end = duration, sourceDuration = duration, originalVideoSource = OriginalVideoDeletion.capture(context, uri))
            }
            require(clips.isNotEmpty()) { context.getString(R.string.l10n_valid_video) }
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
            return project.copy(id = newId, name = appContext.getString(R.string.l10n_copy_project,project.name), createdAt = now, modifiedAt = now).also(::save)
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

    private val editorPreferences get() = appContext.getSharedPreferences("editor_preferences", Context.MODE_PRIVATE)

    /** 현재 편집과 Undo/Redo를 다시 열 때 필요한 원본 자산을 보존합니다. */
    @Synchronized fun writeBackup(project: EditProject, destination: java.io.OutputStream) {
        val saved = projects().firstOrNull { it.id == project.id } ?: error("Project not found")
        val editHistory = readHistory(saved.id)
        val names = backupAssets(saved, editHistory)
        val cursor = editorPreferences.getFloat("cursor.${saved.id}", 0f)
            .takeIf(Float::isFinite)?.toDouble()?.coerceIn(0.0, saved.duration) ?: 0.0
        require(names.size <= 4096)
        val manifest = JSONObject().put("format", "frame-project-backup").put("version", 2)
            .put("project", encode(saved)).put("history", encodeHistory(editHistory)).put("cursor", cursor)
            .toString().toByteArray(Charsets.UTF_8)
        require(manifest.size <= 16*1024*1024)
        val files = names.map { assetFile(saved,it).also { file -> require(file.isFile && file.length()>0) { "Missing media: ${file.name}" } } }
        require(files.sumOf { it.length() } <= 20L*1024*1024*1024)
        java.util.zip.ZipOutputStream(destination).use { zip ->
            zip.putNextEntry(java.util.zip.ZipEntry("project.json"));zip.write(manifest);zip.closeEntry()
            for(file in files) {
                zip.putNextEntry(java.util.zip.ZipEntry("media/"+file.name))
                file.inputStream().buffered().use { it.copyTo(zip) };zip.closeEntry()
            }
        }
    }

    /** Validate and extract in a new project directory. Publish index only after every asset succeeds. */
    @Synchronized fun restoreBackup(source: java.io.InputStream): EditProject {
        val id = UUID.randomUUID().toString().uppercase()
        val staging = File(root,id)
        check(staging.mkdir())
        val input = source.buffered()
        try {
            input.mark(8)
            val header = ByteArray(8)
            val isApple = runCatching { java.io.DataInputStream(input).readFully(header) }.isSuccess &&
                header.contentEquals(AppleProjectArchive.magic)
            input.reset()
            val payload = if (isApple) AppleProjectArchive.read(input, staging, ::validBackupName)
                else readZipBackup(input, staging)
            validateBackupModel(payload.project)
            val expected = backupAssets(payload.project, payload.history)
            require(staging.listFiles().orEmpty().map { it.name }.toSet() == expected) { "Backup media mismatch" }
            val now = Instant.now().toString()
            val restored = payload.project.copy(id = id, createdAt = now, modifiedAt = now, proxySources = emptySet())
            val undo = payload.history.undo.map { it.copy(proxySources = emptySet()) }
            val redo = payload.history.redo.map { it.copy(proxySources = emptySet()) }
            saveHistory(id, undo, redo)
            check(editorPreferences.edit().putFloat("cursor.$id", payload.cursor.coerceAtMost(restored.duration).toFloat()).commit())
            save(restored)
            return restored
        } catch (error: Throwable) {
            AtomicFile(historyFile(id)).delete()
            editorPreferences.edit().remove("cursor.$id").apply()
            staging.deleteRecursively()
            throw error
        }
    }

    internal data class BackupPayload(val project: EditProject, val history: History, val cursor: Double)

    private fun readZipBackup(source: java.io.InputStream, staging: File): BackupPayload {
        val names=mutableSetOf<String>()
        var model: EditProject?=null
        var restoredHistory = History(emptyList(), emptyList())
        var cursor = 0.0
        var total=0L
        val cap=minOf(20L*1024*1024*1024,(root.usableSpace-64L*1024*1024).coerceAtLeast(0L))
        val buffer=ByteArray(64*1024)
        java.util.zip.ZipInputStream(source).use { zip ->
            while(true) {
                val entry=zip.nextEntry?:break
                require(!entry.isDirectory && names.add(entry.name) && names.size<=4097) { "Invalid or duplicate archive entry" }
                if(entry.name=="project.json") {
                    val bytes=java.io.ByteArrayOutputStream()
                    while(true) {
                        val n=zip.read(buffer);if(n<0)break
                        require(bytes.size()+n<=16*1024*1024) { "Backup manifest too large" };bytes.write(buffer,0,n)
                    }
                    val json=JSONObject(bytes.toString("UTF-8"))
                    val version = json.getInt("version")
                    require(json.getString("format") == "frame-project-backup" && version in 1..2)
                    if (version == 2) {
                        restoredHistory = decodeHistory(json.getJSONObject("history"))
                        cursor = json.getDouble("cursor")
                        require(cursor.isFinite() && cursor >= 0)
                    }
                    val projectJson=json.getJSONObject("project")
                    require(projectJson.optInt("schemaVersion",1)==1)
                    model=decode(projectJson).also { validateBackupModel(it) }
                } else {
                    require(entry.name.startsWith("media/"))
                    val name=entry.name.removePrefix("media/")
                    require(validBackupName(name))
                    val output=File(staging,name)
                    check(output.createNewFile())
                    output.outputStream().buffered().use { stream ->
                        while(true) {
                            val n=zip.read(buffer);if(n<0)break
                            total+=n;require(total<=cap) { "Backup too large or insufficient storage" }
                            stream.write(buffer,0,n)
                        }
                    }
                    require(output.length()>0)
                }
                zip.closeEntry()
            }
        }
        return BackupPayload(requireNotNull(model) { "Missing project manifest" }, restoredHistory, cursor)
    }

    private fun validBackupName(name:String):Boolean = name.isNotBlank() && name.length<=240 &&
        name!="." && name!=".." && name.none { it=='/' || it=='\\' || it.code<32 } && File(name).name==name

    private fun backupAssets(project: EditProject, history: History): Set<String> = buildSet {
        addAll(backupAssets(project))
        for (snapshot in history.undo + history.redo) {
            val prior = snapshot.applyTo(project)
            validateBackupModel(prior)
            addAll(backupAssets(prior))
        }
    }

    private fun backupAssets(project:EditProject):Set<String> = buildSet {
        fun addClip(c:EditClip){add(c.fileName);c.interpolationOriginalFile?.let{add(it)};c.appearance.lutFile?.let{add(it)};c.appearance.backdrop?.imageFile?.let{add(it)}}
        project.clips.forEach(::addClip);project.videoLayers.forEach{addClip(it.clip)}
        project.multicamGroups.forEach{g->g.angles.forEach{addClip(it.clip)}}
        project.audio.forEach { add(it.fileName) };project.overlays.mapNotNull { it.imageFile }.forEach { add(it) }
        project.overlays.map{it.font}.filter{it.startsWith("asset:")}.map{it.removePrefix("asset:")}.forEach{require(it.matches(Regex("font_[A-Za-z0-9_-]+[.]font")));add(it)}
    }.also { require(it.all(::validBackupName)) }

    private fun validateBackupModel(project:EditProject) {
        require(project.clips.size<=4096 && project.overlays.size<=4096 && project.audio.size<=4096 && project.videoLayers.size<=4096)
        val clips=project.clips+project.videoLayers.map { it.clip }+project.multicamGroups.flatMap { it.angles.map { angle->angle.clip } }
        require(clips.all { it.start.isFinite() && it.end.isFinite() && it.sourceDuration.isFinite() && it.speed.isFinite() &&
            it.start>=0 && it.end>it.start && it.end<=it.sourceDuration+.01 && it.speed in .25..10.0 })
        require(project.duration.isFinite() && project.duration>=0)
        require(project.audio.all { it.start.isFinite() && it.sourceStart.isFinite() && it.sourceEnd.isFinite() && it.sourceDuration.isFinite() &&
            it.start>=0 && it.sourceStart>=0 && it.sourceEnd>it.sourceStart && it.sourceEnd<=it.sourceDuration+.01 })
        require(project.overlays.all { it.start.isFinite() && it.end.isFinite() && it.end>it.start && it.start>=0 })
        require(project.videoLayers.all { it.start.isFinite() && it.start>=0 })
        require(project.clips.map { it.id }.distinct().size==project.clips.size)
        require(project.overlays.map { it.id }.distinct().size==project.overlays.size)
        require(project.audio.map { it.id }.distinct().size==project.audio.size)
        require(project.videoLayers.map { it.id }.distinct().size==project.videoLayers.size)
    }

    fun rename(project: EditProject, name: String) = save(project.copy(name = name.trim().ifBlank { appContext.getString(R.string.l10n_new_project) }))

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
        put("multicamGroups",encodeMulticam(project.multicamGroups))
        put("defaultTextPosition",JSONObject().put("x",project.defaultTextPosition.x).put("y",project.defaultTextPosition.y))
        put("recentTemplateId",project.recentTemplateId)
        put("tracks",encodeTracks(project.tracks))
        put("compoundGroups",encodeCompounds(project.compoundGroups))
    }

    private fun encodeMulticam(groups:List<MulticamGroup>)=JSONArray().apply{groups.forEach { group ->
        put(JSONObject().put("id",group.id).apply{group.masterAngleId?.let{put("masterAngleId",it)}}.put("angles",JSONArray().apply{group.angles.forEach { angle -> put(JSONObject().put("clip",encodeClip(angle.clip)).put("offset",angle.offset)) }})
            .put("cuts",JSONArray().apply{group.cuts.forEach { cut -> put(JSONObject().put("id",cut.id).put("time",cut.time).put("angleId",cut.angleId)) }}))
    }}
    private fun decodeMulticam(array:JSONArray):List<MulticamGroup> = (0 until minOf(array.length(),256)).mapNotNull{ i ->
        val g=array.optJSONObject(i)?:return@mapNotNull null
        val a=g.optJSONArray("angles")?:return@mapNotNull null
        val c=g.optJSONArray("cuts")?:return@mapNotNull null
        if(a.length() !in 2..4 || c.length() !in 1..256)return@mapNotNull null
        val angles=(0 until a.length()).map{j->val x=a.getJSONObject(j);MulticamAngle(decodeClip(x.getJSONObject("clip")),x.optDouble("offset"))}
        val cuts=(0 until c.length()).map{j->val x=c.getJSONObject(j);MulticamCut(x.optString("id"),x.optDouble("time"),x.optString("angleId"))}
        MulticamGroup(g.optString("id"),angles,cuts,g.optString("masterAngleId").takeIf{v->v.isNotBlank()&&angles.any{it.clip.id==v}}).takeIf{it.valid}
    }

    private fun encodeClip(clip: EditClip) = JSONObject().apply {
        put("id", clip.id); put("fileName", clip.fileName); put("start", clip.start); put("end", clip.end)
        put("speed", clip.speed); put("sourceDuration", clip.sourceDuration)
        put("appearance", EditorFeatureCodec.appearance(clip.appearance)); put("isImage", clip.isImage)
        clip.derivedEditLabel?.let { put("derivedEditLabel", it) }
        if (clip.originalAudioDetached) put("originalAudioDetached", true)
        clip.interpolationOriginalFile?.let{put("interpolationOriginalFile",it)}
        clip.originalVideoSource?.let { put("originalVideoSource", OriginalVideoDeletion.encode(it)) }
        if (clip.splitFragment) put("splitFragment", true)
        clip.speedCurve?.let { c -> put("speedCurve",JSONObject().put("easing",c.easing).put("points",JSONArray().apply { c.points.forEach { put(JSONObject().put("source",it.source).put("speed",it.speed)) } })) }
    }

    private fun decodeClip(clip: JSONObject) = EditClip(
        clip.getString("id"), clip.getString("fileName"), clip.getDouble("start"), clip.getDouble("end"),
        clip.optDouble("speed", 1.0), clip.getDouble("sourceDuration"), EditorFeatureCodec.appearance(clip.optJSONObject("appearance")), clip.optBoolean("isImage"),
        if (clip.has("derivedEditLabel") && !clip.isNull("derivedEditLabel")) clip.getString("derivedEditLabel") else null,
        clip.optJSONObject("speedCurve")?.let { c -> val p=c.optJSONArray("points")?:JSONArray(); ClipSpeedCurve((0 until minOf(p.length(),32)).mapNotNull { i -> p.optJSONObject(i)?.let { SpeedPoint(it.optDouble("source"),it.optDouble("speed")) } },c.optString("easing")).normalized().takeIf { it.points.size>=2 } },
        clip.optBoolean("originalAudioDetached", false),
        clip.optString("interpolationOriginalFile").takeIf{it.isNotBlank()&&it!="null"},
        clip.optJSONObject("originalVideoSource")?.let(OriginalVideoDeletion::decode),
        clip.optBoolean("splitFragment", false),
    )

    private fun encodeOverlay(item: TextOverlay) = JSONObject().apply {
        put("id", item.id); put("text", item.text); put("x", item.x); put("y", item.y)
        put("color", item.color); put("fontSize", item.fontSize); put("start", item.start); put("end", item.end)
        put("scale", item.scale); put("sticker", item.sticker); item.imageFile?.let { put("imageFile", it) }
        item.drawing?.let { put("drawing", DrawingCodec.encode(it)) }
        if(item.fitExplicitLines) put("fitExplicitLines", true)
        item.subtitleGroup?.let{put("subtitleGroup",it)};item.subtitleSourceId?.let{put("subtitleSourceId",it)};item.subtitleLanguage?.let{put("subtitleLanguage",it)}
        if(item.subtitleHidden)put("subtitleHidden",true);if(item.subtitleLocked)put("subtitleLocked",true)
        if(item.design != TextDesign()) put("textDesign", encodeTextDesign(item.design))
        put("style", item.style); put("font", item.font); put("alignment", item.alignment)
        put("animationIn", item.animationIn); put("animationOut", item.animationOut); put("animationLoop", item.animationLoop)
        put("keyframes", JSONArray().apply { item.keyframes.forEach { key -> put(JSONObject().apply {
            put("time", key.time); put("x", key.pose.x); put("y", key.pose.y); put("scale", key.pose.scale)
            put("rotation", key.pose.rotation); put("opacity", key.pose.opacity)
        }) } })
    }

    private fun encodeTextDesign(d: TextDesign) = JSONObject().apply {
        d.background?.let { put("background", it) }
        d.backgroundGradientEnd?.let { put("backgroundGradientEnd", it) }
        put("backgroundGradientAngle",d.backgroundGradientAngle);put("backgroundBorderColor",d.backgroundBorderColor);put("backgroundBorderWidth",d.backgroundBorderWidth)
        put("lineSpacing", d.lineSpacing);put("letterSpacing",d.letterSpacing)
        d.gradientEnd?.let{put("gradientEnd",it)};put("gradientAngle",d.gradientAngle);put("curve",d.curve)
        put("outlineColor", d.outlineColor); put("outlineWidth", d.outlineWidth)
        put("shadowColor", d.shadowColor); put("shadowRadius", d.shadowRadius); put("shadowDistance", d.shadowDistance)
        d.bold?.let { put("bold", it) }; put("italic", d.italic)
    }
    private fun decodeTextDesign(d: JSONObject?): TextDesign {
        if (d == null) return TextDesign()
        fun number(key: String, fallback: Double, min: Float, max: Float): Float =
            d.optDouble(key, fallback).toFloat().takeIf { it.isFinite() }?.coerceIn(min, max) ?: fallback.toFloat()
        return TextDesign(
            background = if (d.has("background") && !d.isNull("background")) d.optLong("background") else null,
            backgroundGradientEnd = if(d.has("backgroundGradientEnd")&&!d.isNull("backgroundGradientEnd"))d.optLong("backgroundGradientEnd")else null,
            backgroundGradientAngle=number("backgroundGradientAngle",0.0,-360f,360f),
            backgroundBorderColor=d.optLong("backgroundBorderColor",0xFFFFFFFFL),backgroundBorderWidth=number("backgroundBorderWidth",0.0,0f,12f),
            lineSpacing = number("lineSpacing", 0.0, 0f, 30f),letterSpacing=number("letterSpacing",0.0,-.1f,.5f),
            outlineColor = d.optLong("outlineColor", 0xFF000000L), outlineWidth = number("outlineWidth", 0.0, 0f, 8f),
            shadowColor = d.optLong("shadowColor", 0xFF000000L), shadowRadius = number("shadowRadius", 0.0, 0f, 12f),
            shadowDistance = number("shadowDistance", 2.0, 0f, 12f),
            gradientEnd=if(d.has("gradientEnd")&&!d.isNull("gradientEnd"))d.optLong("gradientEnd")else null,
            gradientAngle=number("gradientAngle",0.0,-360f,360f),curve=number("curve",0.0,-80f,80f),
            bold = if (d.has("bold") && !d.isNull("bold")) d.optBoolean("bold") else null, italic = d.optBoolean("italic"),
        )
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
            item.optString("animationLoop", "none"), keys, item.optDouble("scale", 1.0).toFloat(), item.optString("imageFile").takeIf { it.isNotBlank() }, item.optBoolean("sticker", item.optString("imageFile").isNotBlank() || item.has("drawing")), item.optJSONArray("drawing")?.let(DrawingCodec::decode), item.optBoolean("fitExplicitLines", false), decodeTextDesign(item.optJSONObject("textDesign")),
            item.optString("subtitleGroup").takeIf{it.isNotBlank()&&it!="null"},item.optString("subtitleSourceId").takeIf{it.isNotBlank()&&it!="null"},
            item.optString("subtitleLanguage").takeIf{it.isNotBlank()&&it!="null"},item.optBoolean("subtitleHidden"),item.optBoolean("subtitleLocked"))
    }

    private fun encodeCompounds(groups:List<CompoundGroup>)=JSONArray().apply{groups.forEach{g->put(JSONObject().put("id",g.id).put("name",g.name).put("members",JSONArray(g.members)))}}
    private fun decodeCompounds(a:JSONArray):List<CompoundGroup> = (0 until minOf(a.length(),10000)).mapNotNull{i->
        val j=a.optJSONObject(i)?:return@mapNotNull null;val members=j.optJSONArray("members")?:return@mapNotNull null
        if(members.length()<2)return@mapNotNull null
        CompoundGroup(j.optString("id"),j.optString("name").take(80),(0 until members.length()).map{members.optString(it)})
    }
    private fun encodeTracks(t:TimelineTracks)=JSONObject().apply{
        put("assignments",JSONObject(t.assignments))
        put("states",JSONObject().apply{t.states.forEach{(id,state)->put(id,JSONObject().put("name",state.name).put("locked",state.locked).put("hidden",state.hidden))}})
        put("order",JSONArray(t.order))
    }
    private fun decodeTracks(j:JSONObject):TimelineTracks {
        val a=j.optJSONObject("assignments")?:JSONObject()
        val s=j.optJSONObject("states")?:JSONObject()
        val o=j.optJSONArray("order")?:JSONArray()
        return TimelineTracks(a.keys().asSequence().take(100000).associateWith{a.optString(it)},
            s.keys().asSequence().take(10000).associateWith{key->val v=s.optJSONObject(key)?:JSONObject();TrackState(v.optString("name").take(80),v.optBoolean("locked"),v.optBoolean("hidden"))},
            (0 until minOf(o.length(),10000)).map{o.optString(it)}.distinct())
    }
    private fun decodeTextPosition(json:JSONObject):TextPosition {
        fun axis(key:String)=json.optDouble(key,.5).takeIf{it.isFinite()}?.toFloat()?.coerceIn(0f,1f)?:.5f
        return TextPosition(axis("x"),axis("y"))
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
            ProjectCanvasRatios.normalized(json.optString("canvasRatio","source")),json.optJSONArray("multicamGroups")?.let(::decodeMulticam)?:emptyList(),
            json.optJSONObject("defaultTextPosition")?.let(::decodeTextPosition)?:TextPosition(),json.optString("recentTemplateId","basic"),json.optJSONObject("tracks")?.let(::decodeTracks)?:TimelineTracks(),json.optJSONArray("compoundGroups")?.let(::decodeCompounds)?:emptyList())
    }
}
