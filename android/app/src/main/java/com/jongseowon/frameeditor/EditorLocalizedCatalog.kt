package com.jongseowon.frameeditor

import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource

/** Translate legacy catalog labels only at the display boundary. Stable IDs and
 * previously serialized model values must not be translated. */
internal fun editorPresetLabelId(value:String):Int?=when(value){
    "기본"->R.string.l10n_default_style
    "클린"->R.string.l10n_clean_style
    "페이퍼"->R.string.l10n_paper_style
    "바이올렛"->R.string.l10n_violet_style
    "시네마"->R.string.l10n_cinema_style
    "시스템"->R.string.l10n_system_font
    "명조"->R.string.l10n_serif_font
    "고정폭"->R.string.l10n_mono_font
    "가운데"->R.string.l10n_center
    "선형"->R.string.l10n_linear
    "가속"->R.string.l10n_ease_in
    "감속"->R.string.l10n_ease_out
    "부드럽게"->R.string.l10n_ease_both
    "유지"->R.string.l10n_hold
    "바운스"->R.string.l10n_bounce
    "탄성"->R.string.l10n_elastic
    "오버슈트"->R.string.l10n_overshoot
    "서서히 등장"->R.string.l10n_fade_in
    "줌 인 등장"->R.string.l10n_zoom_in
    "줌 아웃 등장"->R.string.l10n_zoom_out_in
    "왼쪽에서 등장"->R.string.l10n_slide_left
    "오른쪽에서 등장"->R.string.l10n_slide_right
    "아래에서 등장"->R.string.l10n_slide_bottom
    "위에서 등장"->R.string.l10n_slide_top
    "왼쪽 위에서 등장"->R.string.l10n_diagonal_left
    "오른쪽 아래에서 등장"->R.string.l10n_diagonal_right
    "팝 등장"->R.string.l10n_pop
    "회전 등장"->R.string.l10n_spin_in
    "바운스 등장"->R.string.l10n_bounce_in
    "가로 펼치기"->R.string.l10n_unfold_x
    "세로 펼치기"->R.string.l10n_unfold_y
    "서서히 사라짐"->R.string.l10n_fade_out
    "축소 퇴장"->R.string.l10n_shrink_out
    "확대 퇴장"->R.string.l10n_grow_out
    "왼쪽 퇴장"->R.string.l10n_exit_left
    "오른쪽 퇴장"->R.string.l10n_exit_right
    "위로 퇴장"->R.string.l10n_exit_up
    "아래로 퇴장"->R.string.l10n_exit_down
    "회전 퇴장"->R.string.l10n_spin_out
    "가로 접기"->R.string.l10n_fold_x
    "세로 접기"->R.string.l10n_fold_y
    "호흡"->R.string.l10n_breathe
    "좌우 이동"->R.string.l10n_sway_x
    "상하 이동"->R.string.l10n_sway_y
    "진동"->R.string.l10n_shake
    "좌우 회전"->R.string.l10n_rock
    "부유"->R.string.l10n_float_motion
    "점프"->R.string.l10n_jump
    "무음·저음량 구간 제거"->R.string.l10n_smart_silence
    "음량 급상승 분할"->R.string.l10n_smart_sound
    "음악 박자 추정 분할"->R.string.l10n_smart_beat
    "화면·음량 변화 구간 추출"->R.string.l10n_smart_highlight
    "제거할 무음·저음량 구간을 찾지 못했습니다. 전체가 조용하거나 제거 기준을 충족하지 않으면 삭제하지 않습니다."->R.string.l10n_smart_no_silence
    "분할할 만큼 뚜렷한 음량 급상승 지점을 찾지 못했습니다."->R.string.l10n_smart_no_sound
    "반복되는 박자를 추정할 수 없습니다. 선택 구간에 일정한 리듬이 있는 소리를 넣고 다시 분석해 주세요."->R.string.l10n_smart_no_beat
    "추출할 만큼 뚜렷한 화면·음량 변화 구간을 찾지 못했습니다."->R.string.l10n_smart_no_highlight
    "선택 구간의 오디오 믹스에 분석할 소리가 없습니다."->R.string.l10n_smart_no_mix
    "선택한 영상에서 원본 오디오를 읽을 수 없습니다. 원본 소리가 있는 구간을 선택해 주세요."->R.string.l10n_smart_no_original
    "선택 구간의 오디오 믹스를 분석할 수 없습니다. 재생되는 소리가 있는지 확인해 주세요."->R.string.l10n_smart_mix_error
    "선택 영상의 화면·음량을 분석할 수 없습니다. 영상 재생 상태를 확인해 주세요."->R.string.l10n_smart_visual_error
    "원본 오디오를 읽을 수 없습니다. 영상의 소리가 정상 재생되는지 확인해 주세요."->R.string.l10n_smart_audio_error
    "없음"->R.string.l10n_none
    "두근"->R.string.l10n_pulse
    else->null
}
@Composable internal fun editorPresetLabel(value:String):String {
    val id=editorPresetLabelId(value)
    return if(id==null)value else stringResource(id)
}
internal fun editorPresetLabel(context:Context,value:String):String =
    editorPresetLabelId(value)?.let{context.getString(it)}?:value
