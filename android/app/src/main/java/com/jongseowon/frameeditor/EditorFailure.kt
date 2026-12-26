package com.jongseowon.frameeditor

import android.content.Context
import android.util.Log

/** Engine diagnostics are not UI copy. Keep meaningful known reasons, use the
 * selected locale for them, and avoid exposing unlocalized platform messages. */
internal fun editorFailure(context:Context,error:Throwable,fallback:Int):String {
    if(error is com.jongseowon.frameeditor.media.HdrValidationException)return context.getString(error.messageRes)
    val value=error.message.orEmpty()
    editorPresetLabelId(value)?.let{return context.getString(it)}
    val key=when(value){
        "역재생은 동영상 30초 이하 구간에서 지원합니다."->R.string.l10n_reverse_duration
        "Interpolation requires a full source and a higher target FPS"->R.string.l10n_interpolation_source
        "역재생 파일 저장 공간이 부족합니다."->R.string.l10n_reverse_space
        "선택한 역재생 해상도/FPS를 기기 인코더가 지원하지 않습니다."->R.string.l10n_reverse_encoder
        "Frame blending currently requires AAC audio"->R.string.l10n_blend_aac
        "역재생 인코더가 응답하지 않습니다."->R.string.l10n_encoder_timeout
        "역재생 중 저장 공간이 부족합니다."->R.string.l10n_reverse_space_lost
        "역재생의 원본 프레임을 읽지 못했습니다."->R.string.l10n_source_frame
        "역재생 프레임 수가 선택한 설정과 일치하지 않습니다."->R.string.l10n_reverse_frames
        "역재생 결과의 해상도 또는 재생 길이가 올바르지 않습니다."->R.string.l10n_reverse_result
        "역재생 프레임 GPU 처리 실패"->R.string.l10n_gpu_failed
        "역재생 인코더 프레임 전달 실패"->R.string.l10n_encoder_frame
        "Insufficient reliable camera motion"->R.string.l10n_motion_unreliable
        "오디오 믹스가 비어 있습니다."->R.string.l10n_mix_empty
        "동시에 재생되는 영상 레이어가 너무 많습니다."->R.string.l10n_video_layers_limit
        "동시에 재생되는 오디오 레이어가 너무 많습니다."->R.string.l10n_audio_layers_limit
        "Invalid LUT line"->R.string.l10n_lut_line
        "Unsupported or invalid 3D LUT"->R.string.l10n_lut_format
        "Incomplete 3D LUT"->R.string.l10n_lut_incomplete
        "원본 FPS를 확인하지 못했습니다. 프레임 속도를 선택해 주세요."->R.string.l10n_fps_unknown
        "The selected file has no audio track."->R.string.l10n_no_audio_track
        "The selected file has no video track."->R.string.l10n_no_video_track
        "Project not found"->R.string.l10n_project_not_found
        "Invalid or duplicate archive entry"->R.string.l10n_archive_entry
        "Backup manifest too large"->R.string.l10n_archive_manifest
        "Backup too large or insufficient storage"->R.string.l10n_archive_size
        "Backup media mismatch"->R.string.l10n_archive_mismatch
        "Project copy failed"->R.string.l10n_copy_failed
        "백업 작업 실패"->R.string.l10n_backup_failed
        "영상 처리 실패"->R.string.l10n_processing_failed
        "Freeze frame failed"->R.string.l10n_freeze_failed
        "Frame capture failed"->R.string.l10n_capture_error
        "Save failed"->R.string.l10n_save_failed
        "Preview error"->R.string.l10n_preview_error
        "Sticker render failed"->R.string.l10n_sticker_render
        "지원하지 않는 PCM 형식입니다."->R.string.l10n_pcm_format
        "오디오 디코더가 응답하지 않습니다."->R.string.l10n_audio_decoder
        else->null
    }
    if(key!=null)return context.getString(key)
    if(value.startsWith("오디오 파일이 없습니다: "))return context.getString(R.string.l10n_missing_audio,value.substringAfter(": "))
    if(value.startsWith("프로젝트 미디어가 없습니다: ")||value.startsWith("Missing media: "))return context.getString(R.string.l10n_missing_media,value.substringAfter(": "))
    val known=intArrayOf(R.string.l10n_project_list,R.string.l10n_media_import_failed,R.string.l10n_destination_failed,R.string.l10n_save_output_failed,R.string.l10n_project_save_failed,R.string.l10n_empty_export,R.string.l10n_export_failed,R.string.l10n_export_start_failed,R.string.l10n_rename_failed,R.string.l10n_delete_failed,R.string.l10n_preview_prepare,R.string.l10n_history_failed,R.string.l10n_preview_failed,R.string.l10n_seek_failed,R.string.l10n_preview_stalled,R.string.l10n_mic_settings,R.string.l10n_dictation_android,R.string.l10n_dictation_stop,R.string.l10n_dictation_start,R.string.l10n_changed_import,R.string.l10n_audio_import_failed,R.string.l10n_image_invalid,R.string.l10n_gif_limit,R.string.l10n_gif_failed,R.string.l10n_project_changed,R.string.l10n_sticker_import_failed,R.string.l10n_pip_import_failed,R.string.l10n_record_failed,R.string.l10n_record_short,R.string.l10n_record_save_failed,R.string.l10n_mic_permission,R.string.l10n_changed_retry,R.string.l10n_reverse_failed,R.string.l10n_audio_split,R.string.l10n_duplicate_space,R.string.l10n_analysis_changed,R.string.l10n_analysis_apply_failed,R.string.l10n_proxy_invalid,R.string.l10n_proxy_failed,R.string.l10n_open_file,R.string.l10n_audio_invalid,R.string.l10n_open_selected,R.string.l10n_static_image,R.string.l10n_valid_video,R.string.l10n_new_project,R.string.l10n_export_busy,R.string.l10n_export_folder,R.string.l10n_export_space,R.string.l10n_export_invalid,R.string.l10n_export_space_lost,R.string.l10n_no_dictation,R.string.l10n_no_match,R.string.l10n_dictation_timeout,R.string.l10n_mic_start_failed,R.string.l10n_dictation_error,R.string.l10n_dictation_incomplete,R.string.l10n_dictation_lang,R.string.l10n_dictation_busy,R.string.l10n_model_open,R.string.l10n_model_files,R.string.l10n_model_path,R.string.l10n_model_size,R.string.l10n_model_missing,R.string.l10n_model_save,R.string.l10n_my_filters,R.string.l10n_brightness,R.string.l10n_contrast,R.string.l10n_blur,R.string.l10n_circle,R.string.l10n_rectangle,R.string.l10n_invalid_settings,R.string.l10n_sticker_save,R.string.l10n_capture_failed)
    if(known.any{context.getString(it)==value})return value
    if(BuildConfig.DEBUG)Log.d("FrameEditor",error.javaClass.simpleName)
    return context.getString(fallback)
}
