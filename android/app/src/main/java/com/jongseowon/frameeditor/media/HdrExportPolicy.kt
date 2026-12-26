package com.jongseowon.frameeditor.media

import android.content.Context
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import com.jongseowon.frameeditor.R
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
    fun validate(project:EditProject,repository:ProjectRepository,context:Context){
        fun checkHdr(condition:Boolean,key:Int){if(!condition)throw HdrValidationException(key,context.getString(key))}
        val mode=project.exportOptions.colorMode
        checkHdr(mode in listOf("sdr","hlg","pq"),R.string.l10n_invalid_settings)
        if(mode=="sdr")return
        checkHdr(Build.VERSION.SDK_INT>=33&&project.exportOptions.codec=="hevc",R.string.frame_hdr_device_error)
        checkHdr(project.videoLayers.isEmpty()&&project.overlays.isEmpty(),R.string.frame_hdr_layers_error)
        checkHdr(project.clips.none{it.isImage},R.string.frame_hdr_video_error)
        checkHdr(project.clips.all{clip->
            // These custom shaders use SDR RGB and must not run against HDR linear values.
            val a=clip.appearance
            a.filter=="none"&&a.lutFile==null&&a.chroma==null&&a.personCutout==null&&a.transition=="none"&&
                a==ClipAppearance().copy(pose=a.pose,keys=a.keys,volume=a.volume,fadeIn=a.fadeIn,fadeOut=a.fadeOut,
                    originalGainKeys=a.originalGainKeys,noiseThreshold=a.noiseThreshold,pitchSemitones=a.pitchSemitones,crop=a.crop,fillCanvas=a.fillCanvas,mirror=a.mirror,
                    stabilization=a.stabilization)
        },R.string.frame_hdr_adjustment_error)
        checkHdr(project.clips.distinctBy{it.fileName}.all{runCatching{matchesSource(readColor(repository.mediaFile(project,it)),mode)}.getOrDefault(false)},R.string.frame_hdr_source_error)
    }
}

/** Keep the resource identity across a service/activity locale change. */
internal class HdrValidationException(val messageRes:Int,message:String):IllegalArgumentException(message)
