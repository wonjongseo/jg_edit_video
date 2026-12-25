package com.jongseowon.frameeditor

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.Shader
import android.graphics.Typeface
import android.util.LruCache
import androidx.compose.foundation.Image
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject

internal data class StickerMotif(val id:String,val title:String,val category:String,val keywords:String,
    val palette:List<Int>,val layers:List<JSONObject>,val motion:String?)
internal object SharedStickerPack {
    val styles=listOf("pastel","line","glossy","retro","paper","motion")
    private val cache=LruCache<String,Bitmap>(96)
    fun load(context:Context):List<StickerMotif> {
        val array=JSONArray(context.assets.open("stickers/StickerPack.json").bufferedReader().use { it.readText() })
        return (0 until array.length()).map { i ->
            val x=array.getJSONObject(i);val colors=x.getJSONArray("palette");val layers=x.getJSONArray("layers")
            StickerMotif(x.getString("id"),x.getString("title"),x.getString("category"),x.optString("keywords"),
                (0 until colors.length()).map { Color.parseColor("#"+colors.getString(it)) },
                (0 until layers.length()).map { layers.getJSONObject(it) },x.optString("motion").takeIf { it.isNotBlank()&&it!="null" })
        }
    }
    fun label(context:Context,key:String):String {
        val id=context.resources.getIdentifier("parity_pack_"+key.removePrefix("ui.").replace(Regex("[^a-z0-9_]"),"_"),"string",context.packageName)
        return if(id==0)key.removePrefix("ui.").replace('_',' ') else context.getString(id)
    }
    private val fixed=mapOf("ink" to "#344054","white" to "#FFFFFF","cream" to "#FFF8EC","blush" to "#E97895",
        "pink" to "#F0A1C5","yellow" to "#F9CD64","green" to "#78C3A0","blue" to "#7CA9EB","brown" to "#B88868")
    private fun mix(a:Int,b:Int,t:Float):Int {
        fun v(x:Int,y:Int)=(x+(y-x)*t).toInt().coerceIn(0,255)
        return Color.rgb(v(Color.red(a),Color.red(b)),v(Color.green(a),Color.green(b)),v(Color.blue(a),Color.blue(b)))
    }
    private fun color(m:StickerMotif,role:String,style:String):Int {
        val raw=when(role) {
            "primary" -> m.palette.getOrElse(0){Color.GRAY};"secondary" -> m.palette.getOrElse(1){Color.WHITE}
            "accent" -> m.palette.getOrElse(2){Color.DKGRAY};else -> Color.parseColor(fixed[role]?:"#344054")
        }
        if(role in listOf("ink","white","cream"))return raw
        return when(style){
            "pastel","paper" -> mix(raw,Color.WHITE,if(role=="primary").23f else .15f)
            "retro" -> mix(raw,Color.parseColor("#E98D58"),.16f)
            "line" -> if(role=="primary")mix(raw,Color.WHITE,.8f)else raw
            else -> raw
        }
    }
    private fun path(source:String):Path {
        val t=source.trim().split(Regex("\\s+"));var i=0
        fun n()=t[i++].toFloat()
        return Path().apply { while(i<t.size)when(t[i++]) {
            "M"->moveTo(n(),n());"L"->lineTo(n(),n());"Q"->quadTo(n(),n(),n(),n());"C"->cubicTo(n(),n(),n(),n(),n(),n());"Z"->close()
            else->error("Unsupported vector command")
        } }
    }
    fun thumbnail(m:StickerMotif,style:String):Bitmap {
        val key=m.id+"."+style
        return cache.get(key)?:render(m,style,160).also { cache.put(key,it) }
    }
    fun render(m:StickerMotif,style:String,size:Int):Bitmap {
        require(size in 64..1024)
        val bitmap=Bitmap.createBitmap(size,size,Bitmap.Config.ARGB_8888)
        try {
            val canvas=Canvas(bitmap);canvas.scale(size/100f,size/100f)
            val p=Paint(Paint.ANTI_ALIAS_FLAG).apply {strokeJoin=Paint.Join.ROUND;strokeCap=Paint.Cap.ROUND;typeface=Typeface.create("sans-serif",Typeface.BOLD)}
            val layers=m.layers.map { it to it.optString("path").takeIf(String::isNotEmpty)?.let(::path) }
            val outline=if(style=="retro")3.5f else if(style=="line")3.2f else if(style=="glossy"||style=="motion")1.7f else 2.3f
            if(style=="paper"||style=="retro") {
                p.style=Paint.Style.STROKE;p.strokeWidth=if(style=="paper")6f else 5f;p.color=if(style=="paper")Color.WHITE else Color.DKGRAY
                layers.forEach { (layer,shape)->if(shape!=null&&!layer.optBoolean("line"))canvas.drawPath(shape,p) }
            }
            for((layer,shape) in layers) {
                val role=layer.optString("role");val fill=color(m,role,style)
                p.shader=null;p.color=fill
                if(shape!=null) {
                    val line=layer.optBoolean("line");val stroke=layer.optDouble("width",3.0).toFloat()
                    p.style=if(line)Paint.Style.STROKE else Paint.Style.FILL;p.strokeWidth=stroke
                    if(!line&&(style=="glossy"||style=="motion")&&role!="ink")p.shader=LinearGradient(0f,0f,80f,100f,mix(fill,Color.WHITE,.35f),mix(fill,Color.BLACK,.16f),Shader.TileMode.CLAMP)
                    canvas.drawPath(shape,p);p.shader=null
                    if(!line&&layer.optBoolean("outline",true)) {
                        p.style=Paint.Style.STROKE;p.strokeWidth=outline;p.color=Color.parseColor("#344054");canvas.drawPath(shape,p)
                    }
                } else {
                    val value=layer.optString("text");val box=layer.optJSONArray("box")?:continue
                    if(value.isBlank()||box.length()!=4)continue
                    val x=box.getDouble(0).toFloat();val y=box.getDouble(1).toFloat();val w=box.getDouble(2).toFloat();val h=box.getDouble(3).toFloat()
                    if(w<=0||h<=0)continue
                    val lines=value.split("\n");p.textSize=100f
                    val max=lines.maxOf { p.measureText(it) }.coerceAtLeast(1f)
                    p.textSize=minOf(100*w/max,h/(lines.size*1.12f))*.90f
                    p.textAlign=Paint.Align.CENTER
                    val bg=color(m,layer.optString("textBackgroundRole"),style)
                    val lum=.2126*Color.red(bg)+.7152*Color.green(bg)+.0722*Color.blue(bg)
                    val textColor=if(lum>140)Color.BLACK else Color.WHITE
                    val halo=if(textColor==Color.BLACK)Color.WHITE else Color.BLACK
                    val lineHeight=p.textSize*1.12f
                    lines.forEachIndexed { index,line ->
                        val baseline=y+h/2-(lines.size-1)*lineHeight/2+index*lineHeight-(p.ascent()+p.descent())/2
                        p.style=Paint.Style.STROKE;p.strokeWidth=p.textSize*.09f;p.color=halo;canvas.drawText(line,x+w/2,baseline,p)
                        p.style=Paint.Style.FILL;p.color=textColor;canvas.drawText(line,x+w/2,baseline,p)
                    }
                }
            }
            return bitmap
        } catch(e:Exception){bitmap.recycle();throw e}
    }
}

@Composable
internal fun SharedStickerPackWorkspace(dismiss:()->Unit,onImport:(()->Unit)?=null,choose:(StickerMotif,String)->Unit) {
    val context=LocalContext.current
    val pack by produceState<List<StickerMotif>?>(null,context) {
        value=withContext(Dispatchers.IO){runCatching{SharedStickerPack.load(context)}.getOrDefault(emptyList())}
    }
    var query by remember { mutableStateOf("") };var category by remember { mutableStateOf<String?>(null) }
    var style by remember { mutableStateOf("pastel") }
    val prefs=remember(context){context.getSharedPreferences("frame_sticker_pack",Context.MODE_PRIVATE)}
    var favorites by remember { mutableStateOf(prefs.getStringSet("favorites",emptySet())?.toSet()?:emptySet()) }
    val all=pack.orEmpty()
    val visible=remember(all,category,query,favorites) { all.filter { m->
        (category==null||category=="favorite"&&m.id in favorites||m.category==category)&&
            (query.isBlank()||listOf(m.id,m.keywords,SharedStickerPack.label(context,m.title)).any{it.contains(query,true)})
    } }
    AndroidEditorWorkspace(onDismissRequest=dismiss,title={Text(stringResource(R.string.android_shared_ui_017))},text={
        Column(Modifier.fillMaxSize(),verticalArrangement=Arrangement.spacedBy(8.dp)) {
            Row(Modifier.fillMaxWidth(),verticalAlignment=Alignment.CenterVertically){
                OutlinedTextField(query,{query=it},modifier=Modifier.weight(1f),singleLine=true,label={Text(stringResource(R.string.parity_completion_catalog_search))})
                if(onImport!=null)TextButton(onClick=onImport){Text(stringResource(R.string.parity_ui_import))}
            }
            Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                FilterChip(category==null,{category=null},{Text(stringResource(R.string.parity_completion_catalog_all))})
                FilterChip(category=="favorite",{category="favorite"},{Text("★")})
                all.map{it.category}.distinct().forEach { id->FilterChip(category==id,{category=id},{Text(SharedStickerPack.label(context,id))}) }
            }
            Row(Modifier.horizontalScroll(rememberScrollState()),horizontalArrangement=Arrangement.spacedBy(6.dp)) {
                SharedStickerPack.styles.forEach { id->FilterChip(style==id,{style=id},{Text(stringResource(when(id) { "pastel"->R.string.parity_completion_pack_pastel;"line"->R.string.parity_completion_pack_line;"glossy"->R.string.parity_completion_pack_glossy;"retro"->R.string.parity_completion_pack_retro;"paper"->R.string.parity_completion_pack_paper;else->R.string.parity_completion_pack_motion }))}) }
            }
            if(pack==null)CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally))
            else LazyVerticalGrid(columns=GridCells.Adaptive(100.dp),modifier=Modifier.weight(1f),verticalArrangement=Arrangement.spacedBy(8.dp),horizontalArrangement=Arrangement.spacedBy(8.dp)) {
                items(visible,key={it.id}) { motif->
                    val bitmap by produceState<Bitmap?>(null,motif.id,style) {
                        value=withContext(Dispatchers.Default){runCatching{SharedStickerPack.thumbnail(motif,style)}.getOrNull()}
                    }
                    OutlinedCard(onClick={choose(motif,style)},modifier=Modifier.fillMaxWidth()) {
                        Column(Modifier.fillMaxWidth().padding(6.dp),horizontalAlignment=Alignment.CenterHorizontally) {
                            bitmap?.let { Image(it.asImageBitmap(),SharedStickerPack.label(context,motif.title),Modifier.size(76.dp)) }?:Spacer(Modifier.size(76.dp))
                            Text(SharedStickerPack.label(context,motif.title),maxLines=1,overflow=TextOverflow.Ellipsis)
                            TextButton(onClick={
                                favorites=if(motif.id in favorites)favorites-motif.id else favorites+motif.id
                                prefs.edit().putStringSet("favorites",favorites).apply()
                            }) { Text(if(motif.id in favorites)"★" else "☆") }
                        }
                    }
                }
            }
        }
    },confirmButton={TextButton(onClick=dismiss){Text(stringResource(R.string.android_shared_ui_006))}})
}
