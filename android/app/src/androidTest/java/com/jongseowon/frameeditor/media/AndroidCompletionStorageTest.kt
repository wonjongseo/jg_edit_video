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
