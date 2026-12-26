package com.jongseowon.frameeditor

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.jongseowon.frameeditor.model.*

private val transitionTitles=mapOf(
    "dissolve" to R.string.transition16_dissolve,
    "fade_black" to R.string.transition16_fade_black,
    "fade_white" to R.string.transition16_fade_white,
    "fade_gray" to R.string.transition16_fade_gray,
    "flash" to R.string.transition16_flash,
    "soft_flash" to R.string.transition16_soft_flash,
    "slide_left" to R.string.transition16_slide_left,
    "slide_right" to R.string.transition16_slide_right,
    "slide_up" to R.string.transition16_slide_up,
    "slide_down" to R.string.transition16_slide_down,
    "slide_diagonal" to R.string.transition16_slide_diagonal,
    "cover_left" to R.string.transition16_cover_left,
    "cover_right" to R.string.transition16_cover_right,
    "cover_up" to R.string.transition16_cover_up,
    "cover_down" to R.string.transition16_cover_down,
    "reveal_left" to R.string.transition16_reveal_left,
    "reveal_right" to R.string.transition16_reveal_right,
    "reveal_up" to R.string.transition16_reveal_up,
    "reveal_down" to R.string.transition16_reveal_down,
    "wipe" to R.string.transition16_wipe,
    "wipe_right" to R.string.transition16_wipe_right,
    "wipe_up" to R.string.transition16_wipe_up,
    "wipe_down" to R.string.transition16_wipe_down,
    "wipe_soft" to R.string.transition16_wipe_soft,
    "wipe_diagonal" to R.string.transition16_wipe_diagonal,
    "split_horizontal" to R.string.transition16_split_horizontal,
    "split_vertical" to R.string.transition16_split_vertical,
    "blinds_vertical" to R.string.transition16_blinds_vertical,
    "blinds_horizontal" to R.string.transition16_blinds_horizontal,
    "checker" to R.string.transition16_checker,
    "iris_open" to R.string.transition16_iris_open,
    "iris_close" to R.string.transition16_iris_close,
    "diamond" to R.string.transition16_diamond,
    "box_open" to R.string.transition16_box_open,
    "zoom" to R.string.transition16_zoom,
    "zoom_out" to R.string.transition16_zoom_out,
    "zoom_cross" to R.string.transition16_zoom_cross,
    "spin" to R.string.transition16_spin,
    "spin_reverse" to R.string.transition16_spin_reverse,
    "spin_zoom" to R.string.transition16_spin_zoom,
    "blur" to R.string.transition16_blur,
    "motion_blur_x" to R.string.transition16_motion_blur_x,
    "motion_blur_y" to R.string.transition16_motion_blur_y,
    "pixel" to R.string.transition16_pixel,
    "glitch" to R.string.transition16_glitch,
    "shake" to R.string.transition16_shake,
    "ripple" to R.string.transition16_ripple,
    "film_burn" to R.string.transition16_film_burn
)
private val transitionDetails=mapOf(
    "dissolve" to R.string.transition16_detail_dissolve,
    "fade_black" to R.string.transition16_detail_fade_black,
    "fade_white" to R.string.transition16_detail_fade_white,
    "fade_gray" to R.string.transition16_detail_fade_gray,
    "flash" to R.string.transition16_detail_flash,
    "soft_flash" to R.string.transition16_detail_soft_flash,
    "slide_left" to R.string.transition16_detail_slide_left,
    "slide_right" to R.string.transition16_detail_slide_right,
    "slide_up" to R.string.transition16_detail_slide_up,
    "slide_down" to R.string.transition16_detail_slide_down,
    "slide_diagonal" to R.string.transition16_detail_slide_diagonal,
    "cover_left" to R.string.transition16_detail_cover_left,
    "cover_right" to R.string.transition16_detail_cover_right,
    "cover_up" to R.string.transition16_detail_cover_up,
    "cover_down" to R.string.transition16_detail_cover_down,
    "reveal_left" to R.string.transition16_detail_reveal_left,
    "reveal_right" to R.string.transition16_detail_reveal_right,
    "reveal_up" to R.string.transition16_detail_reveal_up,
    "reveal_down" to R.string.transition16_detail_reveal_down,
    "wipe" to R.string.transition16_detail_wipe,
    "wipe_right" to R.string.transition16_detail_wipe_right,
    "wipe_up" to R.string.transition16_detail_wipe_up,
    "wipe_down" to R.string.transition16_detail_wipe_down,
    "wipe_soft" to R.string.transition16_detail_wipe_soft,
    "wipe_diagonal" to R.string.transition16_detail_wipe_diagonal,
    "split_horizontal" to R.string.transition16_detail_split_horizontal,
    "split_vertical" to R.string.transition16_detail_split_vertical,
    "blinds_vertical" to R.string.transition16_detail_blinds_vertical,
    "blinds_horizontal" to R.string.transition16_detail_blinds_horizontal,
    "checker" to R.string.transition16_detail_checker,
    "iris_open" to R.string.transition16_detail_iris_open,
    "iris_close" to R.string.transition16_detail_iris_close,
    "diamond" to R.string.transition16_detail_diamond,
    "box_open" to R.string.transition16_detail_box_open,
    "zoom" to R.string.transition16_detail_zoom,
    "zoom_out" to R.string.transition16_detail_zoom_out,
    "zoom_cross" to R.string.transition16_detail_zoom_cross,
    "spin" to R.string.transition16_detail_spin,
    "spin_reverse" to R.string.transition16_detail_spin_reverse,
    "spin_zoom" to R.string.transition16_detail_spin_zoom,
    "blur" to R.string.transition16_detail_blur,
    "motion_blur_x" to R.string.transition16_detail_motion_blur_x,
    "motion_blur_y" to R.string.transition16_detail_motion_blur_y,
    "pixel" to R.string.transition16_detail_pixel,
    "glitch" to R.string.transition16_detail_glitch,
    "shake" to R.string.transition16_detail_shake,
    "ripple" to R.string.transition16_detail_ripple,
    "film_burn" to R.string.transition16_detail_film_burn
)
private val transitionCategories=linkedMapOf(
    "popular" to R.string.transition16_category_popular,
    "recent" to R.string.transition16_category_recent,
    "all" to R.string.transition16_category_all,
    "basic" to R.string.transition16_category_basic,
    "move" to R.string.transition16_category_move,
    "wipe" to R.string.transition16_category_wipe,
    "shape" to R.string.transition16_category_shape,
    "zoom" to R.string.transition16_category_zoom,
    "effects" to R.string.transition16_category_effects,
    "favorites" to R.string.transition16_category_favorites
)
@Composable
internal fun TransitionCatalogPanel(selected:String,onSelect:(String)->Unit){
    val context=LocalContext.current
    val prefs=remember{context.getSharedPreferences("editor_preferences",android.content.Context.MODE_PRIVATE)}
    var favorites by remember{mutableStateOf(prefs.getStringSet("transition16_favorites",emptySet()).orEmpty().toSet())}
    var recent by remember{mutableStateOf(prefs.getString("transition16_recent","").orEmpty().split(",").filter{it in AndroidTransitionCatalog.ids})}
    var category by remember{mutableStateOf("popular")}
    var query by remember{mutableStateOf("")}
    fun choose(id:String){onSelect(id)}
    OutlinedTextField(query,{query=it.take(100)},singleLine=true,label={Text(stringResource(R.string.transition16_search))},modifier=Modifier.fillMaxWidth())
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(6.dp)){
        transitionCategories.forEach{(id,label)->FilterChip(category==id,{category=id;query=""},{Text(stringResource(label))})}
    }
    TextButton(onClick={choose("none")},modifier=Modifier.testTag("transition-none")){
        Text(stringResource(R.string.transition16_category_none)+(if(selected=="none")" ✓"else ""))
    }
    val localeQuery=query.trim()
    val ids=if(localeQuery.isNotEmpty())AndroidTransitionCatalog.ids.filter{id->
        id.contains(localeQuery,true)||context.getString(transitionTitles.getValue(id)).contains(localeQuery,true)||
            context.getString(transitionDetails.getValue(id)).contains(localeQuery,true)
    }else when(category){
        "popular"->AndroidTransitionCatalog.popular
        "recent"->recent
        "all"->AndroidTransitionCatalog.ids
        "favorites"->AndroidTransitionCatalog.ids.filter{it in favorites}
        else->AndroidTransitionCatalog.categories[category].orEmpty()
    }
    ids.chunked(2).forEach{row->
        Row(Modifier.fillMaxWidth(),horizontalArrangement=Arrangement.spacedBy(6.dp)){
            row.forEach{id->
                OutlinedCard(onClick={choose(id)},modifier=Modifier.weight(1f).testTag("transition-"+id),
                    colors=CardDefaults.outlinedCardColors(containerColor=if(selected==id)MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surface)){
                    Column(Modifier.padding(8.dp)){
                        Row(verticalAlignment=Alignment.CenterVertically){
                            Text(stringResource(transitionTitles.getValue(id)),Modifier.weight(1f),fontSize=12.sp,maxLines=2,overflow=TextOverflow.Ellipsis)
                            TextButton(onClick={
                                favorites=if(id in favorites)favorites-id else favorites+id
                                prefs.edit().putStringSet("transition16_favorites",favorites).apply()
                            },modifier=Modifier.size(36.dp),contentPadding=PaddingValues(0.dp)){
                                Text(if(id in favorites)"★"else "☆")
                            }
                        }
                        Text(stringResource(transitionDetails.getValue(id)),fontSize=10.sp,maxLines=3)
                    }
                }
            }
            if(row.size<2)Spacer(Modifier.weight(1f))
        }
    }
}
internal fun recordTransitionUsage(context:android.content.Context,id:String){
    if(id !in AndroidTransitionCatalog.ids)return
    val prefs=context.getSharedPreferences("editor_preferences",android.content.Context.MODE_PRIVATE)
    val old=prefs.getString("transition16_recent","").orEmpty().split(",").filter{it in AndroidTransitionCatalog.ids&&it!=id}
    prefs.edit().putString("transition16_recent",(listOf(id)+old).take(20).joinToString(",")).apply()
}
