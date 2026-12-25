package com.jongseowon.frameeditor.media

import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import com.jongseowon.frameeditor.data.ProjectRepository
import com.jongseowon.frameeditor.model.EditProject
import com.jongseowon.frameeditor.model.ClipAppearance
import java.io.File

/** Never silently produce SDR for an HDR export request. Conversion between HLG,
 * PQ and SDR is not implemented here: require matching HDR source metadata. */
internal object HdrExportPolicy {
    data class VideoColor(val mime:String?,val standard:Int?,val transfer:Int?,val profile:Int?)
    fun readColor(file:File):VideoColor?{
        val extractor=MediaExtractor()
        try{
            extractor.setDataSource(file.absolutePath)
            for(i in 0 until extractor.trackCount){
                val f=extractor.getTrackFormat(i)
                val mime=f.getString(MediaFormat.KEY_MIME)
                if(mime?.startsWith("video/")!=true)continue
                fun int(key:String)=if(f.containsKey(key))runCatching{f.getInteger(key)}.getOrNull()else null
                return VideoColor(mime,int(MediaFormat.KEY_COLOR_STANDARD),int(MediaFormat.KEY_COLOR_TRANSFER),int(MediaFormat.KEY_PROFILE))
            }
            return null
        }finally{extractor.release()}
    }
    fun transfer(mode:String)=when(mode){
        "hlg"->MediaFormat.COLOR_TRANSFER_HLG
        "pq"->MediaFormat.COLOR_TRANSFER_ST2084
        else->null
    }
    fun matchesSource(color:VideoColor?,mode:String):Boolean{
        val target=transfer(mode)?:return false
        return color!=null&&color.standard==MediaFormat.COLOR_STANDARD_BT2020&&color.transfer==target
    }
    fun matchesOutput(color:VideoColor?,mode:String):Boolean =
        matchesSource(color,mode)&&color?.mime==MediaFormat.MIMETYPE_VIDEO_HEVC&&
            color?.profile in setOf(MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10,
                MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10,MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10Plus)
    fun validate(project:EditProject,repository:ProjectRepository){
        val mode=project.exportOptions.colorMode
        require(mode in listOf("sdr","hlg","pq"))
        if(mode=="sdr")return
        require(Build.VERSION.SDK_INT>=33&&project.exportOptions.codec=="hevc"){"HDR requires a compatible Android 13+ HEVC encoder."}
        require(project.videoLayers.isEmpty()&&project.overlays.isEmpty()){"HDR overlays and multiple input compositions are not yet validated."}
        require(project.clips.none{it.isImage}){"HDR requires video sources with matching color transfer."}
        require(project.clips.all{clip->
            // These custom shaders use SDR RGB and must not run against HDR linear values.
            val a=clip.appearance
            a.filter=="none"&&a.lutFile==null&&a.chroma==null&&a.personCutout==null&&a.transition=="none"&&
                a==ClipAppearance().copy(pose=a.pose,keys=a.keys,volume=a.volume,fadeIn=a.fadeIn,fadeOut=a.fadeOut,
                    originalGainKeys=a.originalGainKeys,noiseThreshold=a.noiseThreshold,pitchSemitones=a.pitchSemitones,crop=a.crop,fillCanvas=a.fillCanvas,mirror=a.mirror,
                    stabilization=a.stabilization)
        }){"HDR currently supports source clips with basic geometric and audio adjustments only."}
        require(project.clips.distinctBy{it.fileName}.all{matchesSource(readColor(repository.mediaFile(project,it)),mode)}){"Every video source must already use the requested BT.2020 HLG or PQ transfer function."}
    }
}
