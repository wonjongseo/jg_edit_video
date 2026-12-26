package com.jongseowon.frameeditor.data

import android.media.MediaMetadataRetriever
import com.jongseowon.frameeditor.model.AudioGainKey
import com.jongseowon.frameeditor.model.AudioLayer
import com.jongseowon.frameeditor.model.TimelineTracks
import com.jongseowon.frameeditor.model.editorLanes
import com.jongseowon.frameeditor.model.ClipAppearance
import com.jongseowon.frameeditor.model.EditClip
import com.jongseowon.frameeditor.model.EditProject
import com.jongseowon.frameeditor.model.ProjectCanvasRatios
import com.jongseowon.frameeditor.model.ProjectSnapshot
import com.jongseowon.frameeditor.model.TextPosition
import org.json.JSONObject
import java.io.File
import java.io.InputStream
import java.io.RandomAccessFile
import java.security.MessageDigest
import java.text.Normalizer
import java.util.Locale
import java.util.UUID

/** Apple 로컬 백업을 검증하고 현재 Android에서 표현 가능한 편집만 가져옵니다. */
internal object AppleProjectArchive {
    val magic = "FRAMEPK1".toByteArray(Charsets.US_ASCII)
    private const val footerSize = 48L
    private const val manifestLimit = 128 * 1024 * 1024
    private const val chunkLimit = 8 * 1024 * 1024
    private const val reserve = 64L * 1024 * 1024

    fun read(source: InputStream, staging: File, validName: (String) -> Boolean): ProjectRepository.BackupPayload {
        val spool = File.createTempFile("apple-backup-", ".partial", staging.parentFile)
        val buffer = ByteArray(64 * 1024)
        try {
            val cap = minOf(20L * 1024 * 1024 * 1024, (spool.usableSpace - reserve).coerceAtLeast(0))
            spool.outputStream().buffered().use { output ->
                var total = 0L
                while (true) {
                    val count = source.read(buffer)
                    if (count < 0) break
                    total += count
                    require(total <= cap) { "Backup too large or insufficient storage" }
                    output.write(buffer, 0, count)
                }
            }
            return RandomAccessFile(spool, "r").use { archive ->
                val (manifest, mediaEnd) = readManifest(archive)
                require(mediaEnd - magic.size <= (spool.usableSpace - reserve).coerceAtLeast(0))
                archive.seek(magic.size.toLong())
                extract(manifest, archive, mediaEnd, staging, buffer, validName)
                decode(manifest, staging, validName)
            }
        } finally {
            spool.delete()
        }
    }

    private fun readManifest(archive: RandomAccessFile): Pair<JSONObject, Long> {
        require(archive.length() >= magic.size + footerSize)
        require(ByteArray(magic.size).also(archive::readFully).contentEquals(magic))
        archive.seek(archive.length() - footerSize)
        val length = archive.readLong()
        val expected = ByteArray(32).also(archive::readFully)
        require(ByteArray(magic.size).also(archive::readFully).contentEquals(magic))
        val available = archive.length() - footerSize - magic.size
        require(length in 1..minOf(available, manifestLimit.toLong()))
        val offset = archive.length() - footerSize - length
        archive.seek(offset)
        val bytes = ByteArray(length.toInt()).also(archive::readFully)
        require(MessageDigest.getInstance("SHA-256").digest(bytes).contentEquals(expected))
        return JSONObject(bytes.toString(Charsets.UTF_8)) to offset
    }

    private fun extract(manifest: JSONObject, archive: RandomAccessFile, limit: Long, staging: File,
                        buffer: ByteArray, validName: (String) -> Boolean) {
        val files = manifest.getJSONArray("files")
        require(files.length() in 1..4096)
        val names = mutableSetOf<String>()
        for (index in 0 until files.length()) {
            val file = files.getJSONObject(index)
            val name = file.getString("name")
            require(validName(name) && names.add(Normalizer.normalize(name, Normalizer.Form.NFC).lowercase(Locale.ROOT)))
            val size = file.getLong("length")
            require(size in 1..(limit - archive.filePointer))
            val target = File(staging, name)
            check(target.createNewFile())
            val end = archive.filePointer + size
            val chunks = file.getJSONArray("chunks")
            require(chunks.length() > 0)
            target.outputStream().buffered().use { output ->
                for (chunkIndex in 0 until chunks.length()) {
                    val chunk = chunks.getJSONObject(chunkIndex)
                    var remaining = chunk.getInt("length")
                    require(remaining in 1..chunkLimit && remaining <= end - archive.filePointer)
                    val digest = MessageDigest.getInstance("SHA-256")
                    while (remaining > 0) {
                        val count = minOf(remaining, buffer.size)
                        archive.readFully(buffer, 0, count)
                        digest.update(buffer, 0, count)
                        output.write(buffer, 0, count)
                        remaining -= count
                    }
                    val hash = digest.digest().joinToString("") { "%02x".format(it.toInt() and 255) }
                    require(hash == chunk.getString("hash"))
                }
            }
            require(archive.filePointer == end)
        }
        require(archive.filePointer == limit)
    }

    private fun decode(manifest: JSONObject, staging: File, validName: (String) -> Boolean): ProjectRepository.BackupPayload {
        val audioDurations = mutableMapOf<String, Double>()
        val lanes = linkedMapOf<UUID, String>()
        fun EditProject.withAudio(json: JSONObject): EditProject {
            val entries = if (json.isNull("cues")) {
                require(json.isNull("timelineTrackOrder") || json.getJSONArray("timelineTrackOrder").length() == 0)
                return this
            } else json.getJSONArray("cues")
            require(entries.length() <= 4096)
            val assignments = linkedMapOf<String, String>()
            val audio = List(entries.length()) { index ->
                val cue = entries.getJSONObject(index)
                cue.requireFields("id", "file", "label", "start", "sourceStart", "length", "speed",
                    "volume", "fadeInDuration", "fadeOutDuration", "fadeInCurve", "fadeOutCurve",
                    "kind", "volumePoints", "trackID", "duckUnderVoice", "muted", "locked")
                require(cue.isNull("fadeInCurve") || cue.getString("fadeInCurve") == "linear")
                require(cue.isNull("fadeOutCurve") || cue.getString("fadeOutCurve") == "linear")
                require(!cue.optBoolean("duckUnderVoice") && !cue.optBoolean("muted") && !cue.optBoolean("locked"))
                val kind = cue.optString("kind")
                require(kind in setOf("", "music", "effect", "voice"))
                val file = cue.getString("file")
                require(validName(file))
                val sourceDuration = audioDurations.getOrPut(file) { audioDuration(File(staging, file)) }
                val sourceStart = cue.getDouble("sourceStart")
                val sourceEnd = if (cue.isNull("length")) sourceDuration else sourceStart + cue.getDouble("length")
                val start = cue.getDouble("start")
                val speed = cue.getDouble("speed")
                val volume = cue.getDouble("volume")
                val fadeIn = cue.optDouble("fadeInDuration", 0.0)
                val fadeOut = cue.optDouble("fadeOutDuration", 0.0)
                require(sourceStart >= 0 && sourceEnd > sourceStart && sourceEnd <= sourceDuration + .001 &&
                    start.isFinite() && start >= 0 && speed in .25..4.0 && volume in 0.0..1.0 &&
                    fadeIn >= 0 && fadeOut >= 0 && fadeIn + fadeOut <= (sourceEnd - sourceStart) / speed)
                val keys = cue.optJSONArray("volumePoints")
                val gains = List(keys?.length() ?: 0) { keyIndex ->
                    val key = requireNotNull(keys).getJSONObject(keyIndex)
                    key.requireFields("sourceTime", "value")
                    val time = key.getDouble("sourceTime")
                    val multiplier = key.getDouble("value")
                    require(time in sourceStart..sourceEnd && multiplier in 0.0..1.0)
                    AudioGainKey(time, (volume * multiplier).toFloat())
                }
                require(gains.map { it.sourceTime }.distinct().size == gains.size)
                val id = UUID.fromString(cue.getString("id"))
                val lane = if (cue.isNull("trackID")) id else UUID.fromString(cue.getString("trackID"))
                require(assignments.put(id.toString(), lanes.getOrPut(lane) { "audio:${lanes.size}" }) == null)
                AudioLayer(id = id.toString(), fileName = file, name = cue.getString("label"),
                    sourceDuration = sourceDuration, sourceStart = sourceStart, sourceEnd = sourceEnd,
                    start = start, volume = volume.toFloat(), fadeIn = fadeIn, fadeOut = fadeOut,
                    gainKeys = gains, speed = speed, voice = kind == "voice")
            }
            val order = json.optJSONArray("timelineTrackOrder")?.let { saved ->
                List(saved.length()) { index ->
                    val key = saved.getString(index)
                    require(key.startsWith("cue:"))
                    requireNotNull(lanes[UUID.fromString(key.removePrefix("cue:"))])
                }.also { require(it.distinct().size == it.size && it.all(assignments.values::contains)) }
            }.orEmpty()
            val candidate = copy(audio = audio, tracks = TimelineTracks(assignments = assignments,
                order = (order + assignments.values).distinct()))
            require(candidate.editorLanes().all { row -> row.entries.all { assignments[it.id] == row.id } })
            return candidate
        }
        require(manifest.getInt("formatVersion") == 1)
        val metadata = manifest.getJSONObject("project")
        metadata.requireFields("id", "schemaVersion", "name", "createdAt", "modifiedAt", "historyRevision",
            "clips", "canvas", "defaultTextPosition", "recentTemplateID", "cues", "timelineTrackOrder")
        require(metadata.getInt("schemaVersion") == 1)
        val project = EditProject(
            id = UUID.fromString(metadata.getString("id")).toString(),
            name = metadata.getString("name"),
            createdAt = metadata.getString("createdAt"),
            modifiedAt = metadata.getString("modifiedAt"),
            clips = clips(metadata),
            canvasRatio = canvas(metadata),
            defaultTextPosition = position(metadata),
            recentTemplateId = metadata.optString("recentTemplateID").takeIf { !metadata.isNull("recentTemplateID") } ?: "basic"
        ).withAudio(metadata)
        val history = manifest.getJSONObject("history")
        require(history.opt("revision") == metadata.opt("historyRevision") ||
            (history.isNull("revision") && metadata.isNull("historyRevision")))
        fun snapshots(key: String): List<ProjectSnapshot> {
            val list = history.getJSONArray(key)
            require(list.length() <= 50)
            return List(list.length()) { index ->
                val item = list.getJSONObject(index)
                item.requireFields("name", "clips", "canvas", "defaultTextPosition", "recentTemplateID", "cues", "timelineTrackOrder")
                require(item.getString("name") == project.name) { "Unsupported Apple project rename history" }
                ProjectSnapshot.of(project.copy(clips = clips(item), canvasRatio = canvas(item),
                    defaultTextPosition = position(item), audio = emptyList(), tracks = TimelineTracks(),
                    recentTemplateId = item.optString("recentTemplateID").takeIf { !item.isNull("recentTemplateID") } ?: "basic").withAudio(item))
            }
        }
        val cursor = manifest.getDouble("cursor")
        require(cursor.isFinite() && cursor >= 0)
        return ProjectRepository.BackupPayload(project, ProjectRepository.History(snapshots("undo"), snapshots("redo")), cursor)
    }

    private fun audioDuration(file: File): Double {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(file.absolutePath)
            require(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes")
            return requireNotNull(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toDoubleOrNull())
                .div(1000).also { require(it.isFinite() && it > 0) }
        } finally {
            retriever.release()
        }
    }

    private fun clips(json: JSONObject): List<EditClip> {
        val list = json.getJSONArray("clips")
        require(list.length() in 1..4096)
        return List(list.length()) { index ->
            val clip = list.getJSONObject(index)
            clip.requireFields("id", "fileName", "photoLibrarySource", "sourceDuration", "start", "end", "speed",
                "sourceStart", "stillImage", "originalAudioDetached", "volume", "fadeIn", "mirrored", "rotationDegrees")
            require(!clip.optBoolean("stillImage"))
            val start = clip.getDouble("start")
            require(clip.isNull("sourceStart") || clip.getDouble("sourceStart") == start)
            val volume = clip.optDouble("volume", 1.0)
            val rotation = clip.optDouble("rotationDegrees", 0.0)
            require(volume in 0.0..2.0 && rotation in -360.0..360.0)
            require(!clip.optBoolean("fadeIn"))
            val appearance = ClipAppearance()
            EditClip(
                id = UUID.fromString(clip.getString("id")).toString(),
                fileName = clip.getString("fileName"),
                start = start,
                end = clip.getDouble("end"),
                speed = clip.getDouble("speed"),
                sourceDuration = clip.getDouble("sourceDuration"),
                appearance = appearance.copy(volume = volume.toFloat(), mirror = clip.optBoolean("mirrored"),
                    pose = appearance.pose.copy(rotation = rotation.toFloat())),
                originalAudioDetached = clip.optBoolean("originalAudioDetached")
            )
        }
    }

    private fun canvas(json: JSONObject): String {
        val value = json.optString("canvas").takeIf { !json.isNull("canvas") } ?: return "source"
        return ProjectCanvasRatios.normalized(value).also { require(it == value) }
    }

    private fun position(json: JSONObject): TextPosition {
        val position = json.optJSONObject("defaultTextPosition") ?: return TextPosition()
        val x = position.getDouble("x")
        val y = position.getDouble("y")
        require(x in 0.0..1.0 && y in 0.0..1.0)
        return TextPosition(x.toFloat(), y.toFloat())
    }

    private fun JSONObject.requireFields(vararg supported: String) {
        val allowed = supported.toSet()
        require(keys().asSequence().all { it in allowed || isNull(it) }) { "Unsupported Apple project properties" }
    }
}
