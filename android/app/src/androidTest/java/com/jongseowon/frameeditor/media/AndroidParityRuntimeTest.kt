package com.jongseowon.frameeditor.media

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.media.MediaMetadataRetriever
import android.opengl.EGL14
import android.opengl.GLES20
import androidx.media3.common.util.UnstableApi
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs

@RunWith(AndroidJUnit4::class)
@UnstableApi
class AndroidParityRuntimeTest {
    private val instrumentation get() = InstrumentationRegistry.getInstrumentation()
    private val context get() = instrumentation.targetContext

    @Test fun compositedCaptureRendersAtRequestedSize(){
        val dir=File(context.cacheDir,"frame-capture-"+java.util.UUID.randomUUID()).apply{mkdirs()}
        val source=Bitmap.createBitmap(320,240,Bitmap.Config.ARGB_8888).apply{eraseColor(Color.RED)}
        try{
            val repo=ProjectRepository(context,dir)
            val project=EditProject(createdAt="2026-12-29",clips=listOf(EditClip(fileName="capture.png",end=2.0,sourceDuration=2.0,isImage=true)))
            val file=repo.assetFile(project,"capture.png")
            file.parentFile?.mkdirs()
            file.outputStream().use{assertTrue(source.compress(Bitmap.CompressFormat.PNG,100,it))}
            repo.save(project)
            val frame=kotlinx.coroutines.runBlocking{com.jongseowon.frameeditor.renderCompositedCapture(context,project,repo,.5,854)}
            try{
                assertTrue(abs(maxOf(frame.width,frame.height)-854)<=4)
                val center=frame.getPixel(frame.width/2,frame.height/2)
                assertTrue(Color.red(center)>150&&Color.green(center)<100&&Color.blue(center)<100)
            }finally{frame.recycle()}
        }finally{source.recycle();dir.deleteRecursively()}
    }

    @Test fun textBackgroundGradientBorderRenderAndPersist(){
        val style=TextDesign(background=0xFFFF0000L,backgroundGradientEnd=0xFF0000FFL,
            backgroundGradientAngle=0f,backgroundBorderColor=0xFF00FF00L,backgroundBorderWidth=4f)
        val item=TextOverlay(text="FRAME",color=0x00000000L,fontSize=60f,design=style)
        val bitmap=Bitmap.createBitmap(360,360,Bitmap.Config.ARGB_8888)
        val dir=File(context.cacheDir,"text-background-"+java.util.UUID.randomUUID()).apply{mkdirs()}
        try{
            TextArtworkRenderer().draw(Canvas(bitmap),360,360,listOf(item),.5)
            val pixels=IntArray(360*360);bitmap.getPixels(pixels,0,360,0,0,360,360)
            assertTrue(pixels.any{Color.red(it)>150&&Color.blue(it)<100&&Color.alpha(it)>200})
            assertTrue(pixels.any{Color.blue(it)>150&&Color.red(it)<100&&Color.alpha(it)>200})
            assertTrue(pixels.any{Color.green(it)>220&&Color.red(it)<40&&Color.blue(it)<40})
            val repo=ProjectRepository(context,dir)
            val project=EditProject(createdAt="2026-12-26",clips=listOf(EditClip(fileName="sample.mp4",end=3.0,sourceDuration=3.0)),overlays=listOf(item))
            repo.save(project)
            assertEquals(style,repo.projects().single().overlays.single().design)
            repo.saveHistory(project.id,listOf(ProjectSnapshot.of(project)),emptyList())
            assertEquals(style,repo.history(project.id).undo.single().overlays!!.single().design)
        }finally{bitmap.recycle();dir.deleteRecursively()}
    }

    @Test fun allEffectProgramsRenderAndRespectInactiveRanges() {
        val w=256
        val h=192
        val display=EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
        assertNotEquals(EGL14.EGL_NO_DISPLAY,display)
        assertTrue(EGL14.eglInitialize(display,IntArray(1),0,IntArray(1),0))
        val configAttrs=intArrayOf(EGL14.EGL_RED_SIZE,8,EGL14.EGL_GREEN_SIZE,8,EGL14.EGL_BLUE_SIZE,8,
            EGL14.EGL_ALPHA_SIZE,8,EGL14.EGL_RENDERABLE_TYPE,EGL14.EGL_OPENGL_ES2_BIT,
            EGL14.EGL_SURFACE_TYPE,EGL14.EGL_PBUFFER_BIT,EGL14.EGL_NONE)
        val configs=arrayOfNulls<android.opengl.EGLConfig>(1)
        val count=IntArray(1)
        assertTrue(EGL14.eglChooseConfig(display,configAttrs,0,configs,0,1,count,0))
        assertTrue(count[0]>0)
        val config=requireNotNull(configs[0])
        val eglContext=EGL14.eglCreateContext(display,config,EGL14.EGL_NO_CONTEXT,intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION,2,EGL14.EGL_NONE),0)
        val surface=EGL14.eglCreatePbufferSurface(display,config,intArrayOf(EGL14.EGL_WIDTH,w,EGL14.EGL_HEIGHT,h,EGL14.EGL_NONE),0)
        try {
            assertTrue(EGL14.eglMakeCurrent(display,surface,surface,eglContext))
            GLES20.glViewport(0,0,w,h)
            GLES20.glDisable(GLES20.GL_DITHER)
            val input=ByteArray(w*h*4)
            for(y in 0 until h)for(x in 0 until w){
                val i=(y*w+x)*4
                input[i]=((x*5+y*2)%256).toByte()
                input[i+1]=((y*7+x)%256).toByte()
                input[i+2]=(((x/17+y/13)%2)*190+35).toByte()
                input[i+3]=255.toByte()
            }
            val data=ByteBuffer.allocateDirect(input.size).apply{put(input);rewind()}
            val texture=IntArray(1)
            GLES20.glGenTextures(1,texture,0)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D,texture[0])
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_MIN_FILTER,GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_MAG_FILTER,GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_WRAP_S,GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_WRAP_T,GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D,0,GLES20.GL_RGBA,w,h,0,GLES20.GL_RGBA,GLES20.GL_UNSIGNED_BYTE,data)
            fun read():ByteArray {
                val bytes=ByteArray(input.size)
                val buffer=ByteBuffer.allocateDirect(input.size)
                GLES20.glReadPixels(0,0,w,h,GLES20.GL_RGBA,GLES20.GL_UNSIGNED_BYTE,buffer)
                assertEquals(GLES20.GL_NO_ERROR,GLES20.glGetError())
                buffer.rewind();buffer.get(bytes)
                return bytes
            }
            fun difference(a:ByteArray,b:ByteArray):Double = a.indices.sumOf{abs((a[it].toInt() and 255)-(b[it].toInt() and 255))}.toDouble()/a.size
            try {
                assertEquals(121,AndroidVideoEffects.ids.size)
                for(id in AndroidVideoEffects.ids){
                    val effect=AndroidClipEffect(kind=id,sourceStart=.25,sourceEnd=2.0,camcorder=AndroidCamcorderSettings.sample)
                    val program=if(id in AndroidVideoEffects.analogIds)AnalogVideoEffect(effect,0.0,1.0).toGlShaderProgram(context,false)
                        else CatalogVideoEffect(effect,0.0,1.0).toGlShaderProgram(context,false)
                    try{
                        val size=program.configure(w,h)
                        assertEquals(w,size.width);assertEquals(h,size.height)
                        fun frame(us:Long):ByteArray {
                            GLES20.glClearColor(0f,0f,0f,0f)
                            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
                            program.drawFrame(texture[0],us)
                            return read()
                        }
                        val before=frame(100_000)
                        assertTrue("$id changes pixels before its range",difference(input,before)<2.0)
                        val after=frame(2_100_000)
                        assertTrue("$id changes pixels after its range",difference(input,after)<2.0)
                        if(id!="viewfinder"){
                            val difference=listOf(300_000L,670_000L,1_150_000L,1_600_000L).maxOf{difference(before,frame(it))}
                            assertTrue("$id does not visibly change any tested frame: $difference",difference>.05)
                        }
                    }finally{program.release()}
                    if(id=="viewfinder"||id=="camcorder_vhs"){
                        val image=Bitmap.createBitmap(w,h,Bitmap.Config.ARGB_8888)
                        try{
                            val overlay=CamcorderHudOverlay(effect,0.0,1.0)
                            overlay.onDraw(Canvas(image),100_000)
                            val pixels=IntArray(w*h);image.getPixels(pixels,0,w,0,0,w,h)
                            assertTrue("$id HUD visible outside range",pixels.all{Color.alpha(it)==0})
                            overlay.onDraw(Canvas(image),300_000)
                            image.getPixels(pixels,0,w,0,0,w,h)
                            assertTrue("$id HUD missing",pixels.any{Color.alpha(it)>0})
                        }finally{image.recycle()}
                    }
                }
                // PIP 마스크 바깥쪽은 투명, 중심은 원본 픽셀을 유지한다.
                for(shape in listOf("circle","rectangle")){
                    val program=PipMaskEffect(shape).toGlShaderProgram(context,false)
                    try{program.configure(w,h);GLES20.glClearColor(0f,0f,0f,0f);GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT);program.drawFrame(texture[0],0)
                        val mask=read();assertEquals(0,mask[3].toInt() and 255);assertEquals(255,mask[(h/2*w+w/2)*4+3].toInt() and 255)
                    }finally{program.release()}
                }
                // 48개 실제 GPU 전환의 두 마스크 합 및 활성 범위.
                assertEquals(48,AndroidTransitionCatalog.ids.size)
                for(id in AndroidTransitionCatalog.ids){
                    val timing=AndroidTransitionTiming(id,.5,.5)
                    val incoming=BoundaryTransitionEffect(listOf(TransitionWindow(timing,.25,1.25,0.0,true,true))).toGlShaderProgram(context,false)
                    val outgoing=BoundaryTransitionEffect(listOf(TransitionWindow(timing,.25,1.25,0.0,false,true))).toGlShaderProgram(context,false)
                    try{
                        incoming.configure(w,h);outgoing.configure(w,h)
                        fun render(p:androidx.media3.effect.BaseGlShaderProgram,us:Long):ByteArray{
                            GLES20.glClearColor(0f,0f,0f,0f);GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
                            p.drawFrame(texture[0],us);return read()
                        }
                        assertTrue(id+" inactive overlay",render(incoming,100_000).all{it==0.toByte()})
                        for(us in listOf(400_000L,750_000L,1_100_000L)){
                            val a=render(incoming,us);val b=render(outgoing,us)
                            assertTrue(id+" complementary alpha", (3 until a.size step 4).all{k->abs((a[k].toInt() and 255)+(b[k].toInt() and 255)-255)<=2})
                        }
                    }finally{incoming.release();outgoing.release()}
                }
                // 실제 GPU에서 세로 원본의 좌우 여백을 5개 배경 종류로 합성한다.
                val backdropImage=File(context.cacheDir,"canvas-backdrop-"+java.util.UUID.randomUUID()+".png")
                val foreground=Bitmap.createBitmap(w/2,h,Bitmap.Config.ARGB_8888).apply{eraseColor(Color.BLUE)}
                val background=Bitmap.createBitmap(64,64,Bitmap.Config.ARGB_8888).apply{eraseColor(Color.YELLOW)}
                val foregroundTex=IntArray(1)
                try{
                    backdropImage.outputStream().use{check(background.compress(Bitmap.CompressFormat.PNG,100,it))}
                    GLES20.glGenTextures(1,foregroundTex,0);GLES20.glBindTexture(GLES20.GL_TEXTURE_2D,foregroundTex[0])
                    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_MIN_FILTER,GLES20.GL_LINEAR)
                    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_MAG_FILTER,GLES20.GL_LINEAR)
                    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_WRAP_S,GLES20.GL_CLAMP_TO_EDGE)
                    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D,GLES20.GL_TEXTURE_WRAP_T,GLES20.GL_CLAMP_TO_EDGE)
                    android.opengl.GLUtils.texImage2D(GLES20.GL_TEXTURE_2D,0,foreground,0)
                    val styles=listOf(CanvasBackdrop("solid",0xFFFF0000L),CanvasBackdrop("gradient",0xFFFF0000L,0xFF00FF00L),
                        CanvasBackdrop("blur"),CanvasBackdrop("pattern",pattern="checker"),CanvasBackdrop("image",imageFile=backdropImage.name))
                    fun rgb(bytes:ByteArray,x:Int,y:Int):List<Int>{val p=(y*w+x)*4;return (0..2).map{bytes[p+it].toInt() and 255}}
                    for(style in styles){
                        val program=CanvasBackdropEffect(style,androidx.media3.common.util.Size(w,h),false,backdropImage).toGlShaderProgram(context,false)
                        try{
                            assertEquals(w,program.configure(w/2,h).width)
                            GLES20.glViewport(0,0,w,h);GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
                            program.drawFrame(foregroundTex[0],500_000)
                            val rendered=read()
                            val center=rgb(rendered,w/2,h/2);assertTrue(style.mode+" foreground changed",center[2]>240&&center[0]<10)
                            val left=rgb(rendered,10,h/2);val right=rgb(rendered,w-11,h/2)
                            when(style.mode){
                                "solid"->assertTrue(left[0]>240&&left[1]<10)
                                "gradient"->assertTrue(left[0]>right[0]+100&&right[1]>left[1]+100)
                                "blur"->assertTrue(left[2]>240)
                                "pattern"->assertTrue(left[0]>100&&left[1]>100)
                                "image"->assertTrue(left[0]>240&&left[1]>240&&left[2]<10)
                            }
                        }finally{program.release()}
                    }
                }finally{GLES20.glDeleteTextures(1,foregroundTex,0);foreground.recycle();background.recycle();backdropImage.delete()}
                // Every shared grade must compile and modify real pixels, not just have a UI label.
                for(grade in SharedColorGrades.entries) {
                    val program=SharedColorGradeEffect(grade).toGlShaderProgram(context,false)
                    try {
                        program.configure(w,h)
                        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
                        program.drawFrame(texture[0],500_000)
                        val result=read()
                        assertTrue(grade.id+" no visible change",difference(input,result)>.05)
                    }finally{program.release()}
                }
                val region=MosaicRegion(start=.25,end=1.5,box=MosaicBox(.5f,.5f,.4f,.4f),strength=1f,ellipse=false)
                val mosaic=MosaicEffect(region.strength,region,0.0,1.0).toGlShaderProgram(context,false)
                try {
                    mosaic.configure(w,h)
                    mosaic.drawFrame(texture[0],100_000);assertTrue(difference(input,read())<2.0)
                    mosaic.drawFrame(texture[0],500_000);val pixels=read()
                    assertTrue(difference(input,pixels)>.1)
                    // Outside the central rectangle, all four corners retain original pixels.
                    for(y in listOf(5,h-6))for(x in listOf(5,w-6)) {
                        val i=(y*w+x)*4
                        for(c in 0..3)assertTrue(abs((input[i+c].toInt() and 255)-(pixels[i+c].toInt() and 255))<=2)
                    }
                    mosaic.drawFrame(texture[0],1_600_000);assertTrue(difference(input,read())<2.0)
                }finally{mosaic.release()}
            }finally{GLES20.glDeleteTextures(1,texture,0)}
        }finally{
            EGL14.eglMakeCurrent(display,EGL14.EGL_NO_SURFACE,EGL14.EGL_NO_SURFACE,EGL14.EGL_NO_CONTEXT)
            EGL14.eglDestroySurface(display,surface)
            EGL14.eglDestroyContext(display,eglContext)
            EGL14.eglTerminate(display)
        }
    }

    @Test fun packagedAudioAndSavedProjectRoundTrip() {
        for((kind,expected) in listOf("music" to 100,"effects" to 500)){
            val catalog=context.assets.open("$kind/catalog.json").bufferedReader().use{org.json.JSONObject(it.readText())}
            val tracks=catalog.getJSONArray("tracks")
            assertEquals(expected,tracks.length())
            val names=context.assets.list("$kind/full_m4a").orEmpty().toSet()
            assertEquals(expected,names.count{it.endsWith(".m4a")})
            for(i in 0 until tracks.length()){
                val path=tracks.getJSONObject(i).getString("file")
                context.assets.openFd("$kind/$path").use{assertTrue(it.length>0)}
            }
        }
        val dir=File(context.cacheDir,"parity-persistence-"+java.util.UUID.randomUUID()).apply{mkdirs()}
        try{
            val repo=ProjectRepository(context,dir)
            val effect=AndroidClipEffect(kind="camcorder_vhs",sourceStart=.1,sourceEnd=2.0,camcorder=AndroidCamcorderSettings.sample.copy(showREC=false))
            val clip=EditClip(fileName="sample.mp4",end=3.0,sourceDuration=3.0,appearance=ClipAppearance(videoEffects=listOf(effect),fillCanvas=true))
            val layer=AudioLayer(fileName="voice.wav",name="voice",sourceDuration=3.0).withGainKey(.5,0.7f)
            val project=EditProject(createdAt="2026-12-21T00:00:00Z",clips=listOf(clip),audio=listOf(layer),canvasRatio="9:16")
            repo.save(project)
            repo.saveHistory(project.id,listOf(ProjectSnapshot.of(project)),emptyList())
            val restored=repo.projects().single()
            assertEquals(project.clips,restored.clips)
            assertEquals(project.audio,restored.audio)
            assertEquals("9:16",restored.canvasRatio)
            assertEquals(ProjectSnapshot.of(project),repo.history(project.id).undo.single())
        }finally{dir.deleteRecursively()}
    }

    @Test fun corruptIndexNeverOverwritesExistingMediaAndMetadata() {
        val dir=File(context.cacheDir,"parity-corruption-"+java.util.UUID.randomUUID()).apply{mkdirs()}
        try{
            val repo=ProjectRepository(context,dir)
            val clip=EditClip(fileName="sample.mp4",end=3.0,sourceDuration=3.0)
            val project=EditProject(createdAt="2026-12-21T00:00:00Z",clips=listOf(clip))
            val media=repo.assetFile(project,clip.fileName)
            media.parentFile?.mkdirs();media.writeText("original")
            repo.save(project)
            val index=File(dir,"projects.json")
            val valid=index.readText()
            val raw=org.json.JSONArray(valid)
            raw.getJSONObject(0).put("futureField","preserve")
            index.writeText(raw.toString())
            val other=project.copy(id=java.util.UUID.randomUUID().toString())
            repo.save(other)
            val stored=org.json.JSONArray(index.readText())
            assertEquals("preserve",stored.getJSONObject(1).getString("futureField"))
            val damaged="[broken"
            index.writeText(damaged)
            assertTrue(runCatching{repo.save(other)}.isFailure)
            assertTrue(runCatching{repo.delete(project)}.isFailure)
            assertEquals(damaged,index.readText())
            assertEquals("original",media.readText())
            index.writeText(valid)
            assertEquals(project.id,repo.projects().single().id)
        }finally{dir.deleteRecursively()}
    }

    @Test fun exportedMp4IncludesEffectAndCanvas() {
        val dir=File(context.cacheDir,"parity-export-"+java.util.UUID.randomUUID()).apply{mkdirs()}
        val repo=ProjectRepository(context,dir)
        val clip=EditClip(fileName="sample_a.mp4",end=2.0,sourceDuration=3.0)
        val base=EditProject(createdAt="2026-12-21T00:00:00Z",clips=listOf(clip),canvasRatio="1:1",
            exportOptions=ExportOptions(height=320,fpsLimit=30,bitrateMbps=2))
        val source=repo.assetFile(base,clip.fileName)
        source.parentFile?.mkdirs()
        context.assets.open("tutorial/sample_a.mp4").use{input->source.outputStream().use{input.copyTo(it)}}
        fun export(project:EditProject,name:String):File{
            val output=File(dir,name)
            val finished=CountDownLatch(1)
            val outcome=AtomicReference<Result<File>>()
            val renderer=MediaRenderer(context,repo)
            instrumentation.runOnMainSync {
                try{renderer.export(project,output,{},{result->outcome.set(result);finished.countDown()})}
                catch(e:Exception){outcome.set(Result.failure(e));finished.countDown()}
            }
            try{
                assertTrue("MP4 export timed out",finished.await(120,TimeUnit.SECONDS))
                return requireNotNull(outcome.get()).getOrElse{throw AssertionError("Export fixture $name: "+it.message,it)}
            }finally{instrumentation.runOnMainSync{renderer.cancel()}}
        }
        fun pixels(file:File):IntArray{
            val reader=MediaMetadataRetriever()
            try{
                reader.setDataSource(file.absolutePath)
                assertEquals("320",reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH))
                assertEquals("320",reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT))
                val frame=requireNotNull(reader.getFrameAtTime(1_000_000,MediaMetadataRetriever.OPTION_CLOSEST))
                val scaled=Bitmap.createScaledBitmap(frame,64,64,true)
                try{return IntArray(4096).also{scaled.getPixels(it,0,64,0,0,64,64)}}
                finally{if(scaled!==frame)scaled.recycle();frame.recycle()}
            }finally{reader.release()}
        }
        try{
            val original=pixels(export(base,"base.mp4"))
            // 합성 이미지와 배경 파일이 실제 MP4 출력 및 백업/복원에 포함된다.
            val photo=EditClip(fileName="foreground.png",end=2.0,sourceDuration=2.0,isImage=true,
                appearance=ClipAppearance(backdrop=CanvasBackdrop("image",imageFile="background.png")))
            val photoProject=base.copy(clips=listOf(photo))
            for((name,color) in listOf("foreground.png" to Color.BLUE,"background.png" to Color.YELLOW)){
                val image=Bitmap.createBitmap(160,90,Bitmap.Config.ARGB_8888).apply{eraseColor(color)}
                try{repo.assetFile(photoProject,name).outputStream().use{check(image.compress(Bitmap.CompressFormat.PNG,100,it))}}finally{image.recycle()}
            }
            repo.save(photoProject)
            val archive=java.io.ByteArrayOutputStream();repo.writeBackup(photoProject,archive)
            val restored=repo.restoreBackup(java.io.ByteArrayInputStream(archive.toByteArray()))
            assertEquals(photo.appearance.backdrop,restored.clips.single().appearance.backdrop)
            assertTrue(repo.assetFile(restored,"background.png").isFile)
            val withBackdrop=pixels(export(restored,"backdrop.mp4"))
            val corner=withBackdrop[5*64+5];val center=withBackdrop[32*64+32]
            assertTrue("image backdrop not rendered",Color.red(corner)>180&&Color.green(corner)>180&&Color.blue(corner)<80)
            assertTrue("foreground changed",Color.blue(center)>180&&Color.red(center)<80)
            val custom=export(base.copy(canvasRatio="7:5"),"custom.mp4")
            val customReader=MediaMetadataRetriever()
            try{
                customReader.setDataSource(custom.absolutePath)
                assertEquals("448",customReader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH))
                assertEquals("320",customReader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT))
            }finally{customReader.release()}
            val red=EditClip(id="red",fileName="red.png",end=1.0,sourceDuration=1.0,isImage=true)
            val blue=EditClip(id="blue",fileName="blue.png",end=1.0,sourceDuration=1.0,isImage=true)
            for((name,color) in listOf(red.fileName to Color.RED,blue.fileName to Color.BLUE)){
                val image=Bitmap.createBitmap(160,160,Bitmap.Config.ARGB_8888).apply{eraseColor(color)}
                try{repo.assetFile(base,name).outputStream().use{check(image.compress(Bitmap.CompressFormat.PNG,100,it))}}finally{image.recycle()}
            }
            val pair=base.copy(clips=listOf(red,blue)).applyTransition(red.id,red.appearance.copy(transition="wipe",transitionBefore=.4,transitionAfter=.4),false)
            val wipe=export(pair,"transition-wipe.mp4")
            val reader=MediaMetadataRetriever()
            try{
                reader.setDataSource(wipe.absolutePath)
                assertEquals(2.0,requireNotNull(reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)).toDouble()/1000,.15)
                for(time in listOf(950_000L,1_050_000L)){
                    val frame=requireNotNull(reader.getFrameAtTime(time,MediaMetadataRetriever.OPTION_CLOSEST))
                    try{
                        val l=frame.getPixel(frame.width/8,frame.height/2);val r=frame.getPixel(frame.width*7/8,frame.height/2)
                        assertTrue("wipe must expose incoming blue on left at $time: "+Integer.toHexString(l),Color.blue(l)>160&&Color.red(l)<90)
                        assertTrue("wipe must preserve outgoing red on right at $time: "+Integer.toHexString(r),Color.red(r)>160&&Color.blue(r)<90)
                    }finally{frame.recycle()}
                }
            }finally{reader.release()}
            // 실제 합성 프레임에서 PIP 위치 키가 움직이며 JSON/백업 복원도 유지되는지 확인.
            val pip=VideoLayer(clip=red.copy(id="moving-pip"),start=0.0,x=.25f,y=.5f,scale=.3f)
                .editPlacementKey(0.0,ClipMotionChannel.X,.25f,true)
                .editPlacementKey(1.0,ClipMotionChannel.X,.75f,true)
            val motionProject=base.copy(clips=listOf(blue),videoLayers=listOf(pip))
            repo.save(motionProject)
            val motionArchive=java.io.ByteArrayOutputStream();repo.writeBackup(motionProject,motionArchive)
            val motionRestored=repo.restoreBackup(java.io.ByteArrayInputStream(motionArchive.toByteArray()))
            assertEquals(pip.placementKeys,motionRestored.videoLayers.single().placementKeys)
            val moving=export(motionRestored,"pip-motion.mp4")
            val motionReader=MediaMetadataRetriever()
            try{
                motionReader.setDataSource(moving.absolutePath)
                for((time,leftRed) in listOf(100_000L to true,900_000L to false)){
                    val frame=requireNotNull(motionReader.getFrameAtTime(time,MediaMetadataRetriever.OPTION_CLOSEST))
                    try{
                        val l=frame.getPixel(frame.width*3/10,frame.height/2);val r=frame.getPixel(frame.width*7/10,frame.height/2)
                        val foreground=if(leftRed)l else r;val background=if(leftRed)r else l
                        assertTrue("PIP placement at $time: "+Integer.toHexString(foreground),Color.red(foreground)>160&&Color.blue(foreground)<90)
                        assertTrue("PIP background at $time: "+Integer.toHexString(background),Color.blue(background)>160&&Color.red(background)<90)
                    }finally{frame.recycle()}
                }
            }finally{motionReader.release()}
            val inverted=base.copy(clips=listOf(clip.copy(appearance=ClipAppearance(videoEffects=listOf(AndroidClipEffect(kind="invert",sourceStart=0.0,sourceEnd=2.0))))))
            val changed=pixels(export(inverted,"effect.mp4"))
            val difference=original.indices.sumOf{i->abs(Color.red(original[i])-Color.red(changed[i]))+
                abs(Color.green(original[i])-Color.green(changed[i]))+abs(Color.blue(original[i])-Color.blue(changed[i]))}.toDouble()/(original.size*3)
            assertTrue("exported effect is not visible: $difference",difference>12.0)
            val curved=clip.copy(start=.25,end=2.0,speedCurve=ClipSpeedCurve(listOf(SpeedPoint(0.0,.75),SpeedPoint(1.0,1.5),SpeedPoint(2.0,.8)),"smooth"))
            val curveOutput=export(base.copy(clips=listOf(curved)),"curve.mp4")
            val retriever=MediaMetadataRetriever()
            try {
                retriever.setDataSource(curveOutput.absolutePath)
                val actual=requireNotNull(retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)).toDouble()/1000
                assertEquals("Trimmed speed curve export duration",curved.duration,actual,.20)
            }finally{retriever.release()}
            val second=clip.copy(id="camera-b",appearance=ClipAppearance(filter="negative"))
            val group=MulticamGroup(angles=listOf(MulticamAngle(clip),MulticamAngle(second)),cuts=listOf(MulticamCut(time=0.0,angleId=clip.id),MulticamCut(time=1.0,angleId=second.id)))
            assertEquals(2.0,group.render().sumOf{it.duration},.001)
            val multicam=base.copy(clips=group.render(),multicamGroups=listOf(group))
            assertTrue(export(multicam,"multicam.mp4").length()>0)

        }finally{dir.deleteRecursively()}
    }
}
