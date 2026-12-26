package com.jongseowon.frameeditor.media

import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.jongseowon.frameeditor.SharedStickerPack
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayOutputStream
import java.io.ByteArrayInputStream
import java.io.File
import java.util.UUID
import java.util.zip.ZipOutputStream
import java.util.zip.ZipEntry

@RunWith(AndroidJUnit4::class)
class AndroidCompletionStorageTest {
    private val context get()=InstrumentationRegistry.getInstrumentation().targetContext
    @Test fun backupRoundTripAndRejectTraversal() {
        val dir=File(context.cacheDir,"parity-backup-"+UUID.randomUUID()).apply{mkdirs()}
        try {
            val repo=ProjectRepository(context,dir)
            val region=MosaicRegion(start=0.0,end=4.0).withKey(2.0,MosaicBox(.3f,.4f,.2f,.2f))
            val drawing=DrawingDocument().append(DrawingStroke("pen",0xFFFFFFFF,.02f,1f,listOf(DrawingPoint(.2f,.2f),DrawingPoint(.8f,.8f))))
            val clip=EditClip(fileName="test.mp4",end=4.0,sourceDuration=4.0,appearance=ClipAppearance(filter="grade_clear_day",mosaicRegions=listOf(region)))
            val project=EditProject(createdAt="2026-12-24T00:00:00Z",clips=listOf(clip),overlays=listOf(TextOverlay(text="",start=0.0,end=3.0,drawing=drawing)),audio=listOf(AudioLayer(fileName="test.m4a",name="sound",sourceDuration=4.0,speed=2.0)))
            repo.assetFile(project,"test.mp4").apply{parentFile?.mkdirs();writeBytes(byteArrayOf(1,2,3))}
            repo.assetFile(project,"test.m4a").writeBytes(byteArrayOf(4,5,6))
            repo.save(project)
            val bytes=ByteArrayOutputStream().apply{repo.writeBackup(project,this)}.toByteArray()
            val restored=repo.restoreBackup(ByteArrayInputStream(bytes))
            assertNotEquals(project.id,restored.id)
            assertEquals(project.clips,restored.clips);assertEquals(project.overlays,restored.overlays);assertEquals(project.audio,restored.audio)
            assertArrayEquals(byteArrayOf(1,2,3),repo.assetFile(restored,"test.mp4").readBytes())
            assertArrayEquals(byteArrayOf(4,5,6),repo.assetFile(restored,"test.m4a").readBytes())
            val bad=ByteArrayOutputStream()
            ZipOutputStream(bad).use { it.putNextEntry(ZipEntry("media/../../escape"));it.write(1);it.closeEntry() }
            assertTrue(runCatching { repo.restoreBackup(ByteArrayInputStream(bad.toByteArray())) }.isFailure)
            assertEquals(2,repo.projects().size)
            assertFalse(File(dir,"escape").exists())
        }finally{dir.deleteRecursively()}
    }
    @Test fun backupRestoresHistoryOnlyMediaAndCursor() {
        val directory = File(context.cacheDir, "backup-history-" + UUID.randomUUID()).apply { mkdirs() }
        val preferences = context.getSharedPreferences("editor_preferences", android.content.Context.MODE_PRIVATE)
        val current = EditClip(fileName = "current.mp4", end = 4.0, sourceDuration = 4.0)
        val project = EditProject(createdAt = "2026-12-24T00:00:00Z", clips = listOf(current))
        var restoredId: String? = null
        try {
            val repository = ProjectRepository(context, directory)
            val removed = current.copy(fileName = "removed.mp4")
            val undo = ProjectSnapshot.of(project.copy(clips = listOf(removed)))
            val redo = ProjectSnapshot.of(project.copy(clips = listOf(current.copy(end = 3.0))))
            repository.assetFile(project, current.fileName).apply {
                parentFile?.mkdirs()
                writeBytes(byteArrayOf(1, 2))
            }
            repository.assetFile(project, removed.fileName).writeBytes(byteArrayOf(3, 4))
            repository.save(project)
            repository.saveHistory(project.id, listOf(undo), listOf(redo))
            preferences.edit().putFloat("cursor.${project.id}", 2.25f).commit()
            val archive = ByteArrayOutputStream().apply { repository.writeBackup(project, this) }
            val restored = repository.restoreBackup(ByteArrayInputStream(archive.toByteArray()))
            restoredId = restored.id

            assertEquals(listOf(undo), repository.history(restored.id).undo)
            assertEquals(listOf(redo), repository.history(restored.id).redo)
            assertEquals(2.25f, preferences.getFloat("cursor.${restored.id}", -1f), 0f)
            assertArrayEquals(byteArrayOf(3, 4), repository.assetFile(restored, removed.fileName).readBytes())
        } finally {
            preferences.edit().remove("cursor.${project.id}").apply()
            restoredId?.let { preferences.edit().remove("cursor.$it").apply() }
            directory.deleteRecursively()
        }
    }

    @Test fun restoresAppleVideoArchiveAndRejectsCorruptionOrUnsupportedEdits() {
        val directory = File(context.cacheDir, "apple-backup-" + UUID.randomUUID()).apply { mkdirs() }
        val preferences = context.getSharedPreferences("editor_preferences", android.content.Context.MODE_PRIVATE)
        val media = byteArrayOf(1, 2, 3, 4)
        val audio = java.nio.ByteBuffer.allocate(16044).order(java.nio.ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray()).putInt(16036).put("WAVEfmt ".toByteArray())
            putInt(16).putShort(1).putShort(1).putInt(8000).putInt(16000).putShort(2).putShort(16)
            put("data".toByteArray()).putInt(16000)
        }.array()
        lateinit var restoredId: String
        fun digest(bytes: ByteArray) = java.security.MessageDigest.getInstance("SHA-256").digest(bytes)
        fun archive(unsupported: Boolean = false, damaged: Boolean = false): ByteArray {
            val clip = org.json.JSONObject().put("id", UUID.randomUUID().toString()).put("fileName", "source.mov")
                .put("start", 1.0).put("sourceStart", 1.0).put("end", 4.0)
                .put("speed", 2.0).put("sourceDuration", 5.0)
            val project = org.json.JSONObject().put("id", UUID.randomUUID().toString()).put("schemaVersion", 1)
                .put("name", "Apple edit").put("createdAt", "2026-12-24T00:00:00Z")
                .put("modifiedAt", "2026-12-24T00:00:00Z").put("clips", org.json.JSONArray().put(clip))
            val lane = UUID.randomUUID().toString()
            val cue = org.json.JSONObject().put("id", UUID.randomUUID().toString()).put("file", "voice.wav")
                .put("label", "Voice").put("sourceStart", .125).put("length", .75).put("start", .25)
                .put("speed", 1.0).put("volume", .8).put("fadeInDuration", .1).put("trackID", lane)
                .put("volumePoints", org.json.JSONArray().put(org.json.JSONObject().put("sourceTime", .5).put("value", .5)))
            project.put("cues", org.json.JSONArray().put(cue))
                .put("timelineTrackOrder", org.json.JSONArray().put("cue:$lane"))
            if (unsupported) project.put("overlays", org.json.JSONArray().put(org.json.JSONObject().put("text", "Keep me")))
            val snapshot = org.json.JSONObject().put("name", "Apple edit")
                .put("clips", org.json.JSONArray().put(org.json.JSONObject(clip.toString()).put("end", 5.0)))
            val history = org.json.JSONObject().put("undo", org.json.JSONArray().put(snapshot)).put("redo", org.json.JSONArray())
            fun file(name: String, data: ByteArray): org.json.JSONObject {
                val chunk = org.json.JSONObject().put("length", data.size)
                    .put("hash", digest(data).joinToString("") { "%02x".format(it.toInt() and 255) })
                return org.json.JSONObject().put("name", name).put("length", data.size)
                    .put("chunks", org.json.JSONArray().put(chunk))
            }
            val manifest = org.json.JSONObject().put("formatVersion", 1).put("project", project)
                .put("history", history).put("cursor", .75).put("files", org.json.JSONArray()
                    .put(file("source.mov", media)).put(file("voice.wav", audio)))
                .toString().toByteArray()
            val bytes = ByteArrayOutputStream()
            java.io.DataOutputStream(bytes).use {
                it.writeBytes("FRAMEPK1")
                it.write(if (damaged) byteArrayOf(4, 3, 2, 1) else media)
                it.write(audio)
                it.write(manifest)
                it.writeLong(manifest.size.toLong())
                it.write(digest(manifest))
                it.writeBytes("FRAMEPK1")
            }
            return bytes.toByteArray()
        }
        try {
            val repository = ProjectRepository(context, directory)
            val restored = repository.restoreBackup(ByteArrayInputStream(archive()))
            restoredId = restored.id
            assertEquals("Apple edit", restored.name)
            assertEquals(1.5, restored.duration, 1e-8)
            assertEquals(5.0, repository.history(restored.id).undo.single().clips.single().end, 1e-8)
            assertEquals(.75f, preferences.getFloat("cursor.${restored.id}", -1f), 0f)
            assertArrayEquals(media, repository.assetFile(restored, "source.mov").readBytes())
            val restoredAudio = restored.audio.single()
            assertEquals("voice.wav", restoredAudio.fileName)
            assertEquals(1.0, restoredAudio.sourceDuration, .001)
            assertEquals(.125, restoredAudio.sourceStart, 1e-8)
            assertEquals(.875, restoredAudio.sourceEnd, 1e-8)
            assertEquals(.1, restoredAudio.fadeIn, 1e-8)
            assertEquals(.4f, restoredAudio.gainKeys.single().gain, 1e-6f)
            assertArrayEquals(audio, repository.assetFile(restored, "voice.wav").readBytes())
            val savedProjects = repository.projects()
            assertEquals(listOf(restored.id), savedProjects.map { it.id })
            assertTrue(runCatching { repository.restoreBackup(ByteArrayInputStream(archive(damaged = true))) }.isFailure)
            assertTrue(runCatching { repository.restoreBackup(ByteArrayInputStream(archive(unsupported = true))) }.isFailure)
            assertEquals(savedProjects, repository.projects())
        } finally {
            runCatching { preferences.edit().remove("cursor.$restoredId").apply() }
            directory.deleteRecursively()
        }
    }

    @Test fun speedCurveAndMulticamSurviveSaveHistoryAndBackup(){
        val dir=File(context.cacheDir,"advanced-storage-"+UUID.randomUUID()).apply{mkdirs()}
        try{
            val repo=ProjectRepository(context,dir)
            val curve=ClipSpeedCurve(listOf(SpeedPoint(0.0,.5),SpeedPoint(4.0,2.0)),"smooth")
            val a=EditClip(fileName="a.mp4",end=4.0,sourceDuration=4.0,speedCurve=curve)
            val b=EditClip(fileName="b.mp4",end=4.0,sourceDuration=4.0)
            val original=EditProject(createdAt="2026-12-24T00:00:00Z",clips=listOf(a,b))
            for(c in original.clips)repo.assetFile(original,c.fileName).apply{parentFile?.mkdirs();writeBytes(byteArrayOf(1,2,3))}
            val group=MulticamGroup(angles=listOf(MulticamAngle(a),MulticamAngle(b,.25)),cuts=listOf(MulticamCut(time=0.0,angleId=a.id)))
            val project=requireNotNull(group.replace(original,listOf(a.id,b.id)))
            repo.save(project);repo.saveHistory(project.id,listOf(ProjectSnapshot.of(original)),listOf(ProjectSnapshot.of(project)))
            assertEquals(project.multicamGroups,repo.projects().single().multicamGroups)
            assertEquals(project.clips,repo.projects().single().clips)
            assertEquals(ProjectSnapshot.of(original),repo.history(project.id).undo.single())
            assertEquals(ProjectSnapshot.of(project),repo.history(project.id).redo.single())
            val data=ByteArrayOutputStream().apply{repo.writeBackup(project,this)}.toByteArray()
            val imported=repo.restoreBackup(ByteArrayInputStream(data))
            assertEquals(project.multicamGroups,imported.multicamGroups)
            assertEquals(project.clips,imported.clips)
            assertTrue(repo.assetFile(imported,"b.mp4").isFile)
        }finally{dir.deleteRecursively()}
    }
    @Test fun originalStickerCatalogAllMotifsRender() {
        val pack=SharedStickerPack.load(context)
        assertEquals(225,pack.size)
        assertEquals(pack.size,pack.map{it.id}.distinct().size)
        for(m in pack) {
            val bitmap=SharedStickerPack.render(m,"pastel",96)
            try {
                val pixels=IntArray(96*96);bitmap.getPixels(pixels,0,96,0,0,96,96)
                assertTrue("empty motif "+m.id,pixels.any { (it ushr 24)>0 })
            } finally { bitmap.recycle() }
        }
        for(style in SharedStickerPack.styles)SharedStickerPack.render(pack.first(),style,96).recycle()
    }
}
