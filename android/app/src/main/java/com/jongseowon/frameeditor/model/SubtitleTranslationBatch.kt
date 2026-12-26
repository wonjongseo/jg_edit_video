package com.jongseowon.frameeditor.model

/** 각 문맥 요청은 같은 행의 연속 구간, 같은 언어, 최대 6개/3600 UTF-8 바이트만 묶는다. */
internal object SubtitleTranslationBatch{
    fun plan(project:EditProject,items:List<TextOverlay>,languages:Map<String,String>,context:Boolean):List<List<TextOverlay>>{
        if(!context)return items.map{listOf(it)}
        val tracks=project.editorLanes().flatMap{l->l.entries.map{it.id to l.id}}.toMap()
        val selected=items.map{it.id}.toSet()
        val batches=mutableListOf<List<TextOverlay>>()
        for(all in project.overlays.groupBy{tracks[it.id]?:it.id}.values){
            var batch=mutableListOf<TextOverlay>();var length=0
            fun flush(){if(batch.isNotEmpty()){batches.add(batch.toList());batch=mutableListOf();length=0}}
            for(item in all.sortedWith(compareBy<TextOverlay>{it.start}.thenBy{it.id})){
                if(item.id !in selected){flush();continue}
                val previous=batch.lastOrNull()
                if(previous!=null&&(languages[previous.id]!=languages[item.id]||item.start-previous.end>2.0||
                    item.start<previous.end-.001||batch.size>=6||length+item.text.toByteArray(Charsets.UTF_8).size>3600))flush()
                batch.add(item);length+=item.text.toByteArray(Charsets.UTF_8).size
            }
            flush()
        }
        return batches
    }
    private fun marker(nonce:String,index:Int)="[[FRAME_"+nonce+"_"+index+"]]"
    fun encode(items:List<TextOverlay>,nonce:String)=items.mapIndexed{i,item->marker(nonce,i)+"\n"+item.text}.joinToString("\n")+"\n"+marker(nonce,items.size)
    /** 경계가 변형/누락/재정렬되거나 원본의 명시 줄 수가 달라지면 개별 번역으로 복귀. */
    fun decode(items:List<TextOverlay>,nonce:String,value:String):List<String>?{
        val marks=(0..items.size).map{marker(nonce,it)}
        if(marks.any{value.indexOf(it)<0||value.indexOf(it)!=value.lastIndexOf(it)})return null
        if(!value.substringBefore(marks.first()).isBlank()||!value.substringAfter(marks.last()).isBlank())return null
        val result=items.indices.map{i->
            val from=value.indexOf(marks[i])+marks[i].length;val to=value.indexOf(marks[i+1])
            if(to<from)return null
            val block=value.substring(from,to).replace("\r\n","\n").removePrefix("\n").removeSuffix("\n")
            val old=SubtitleLineLayout.lines(items[i].text);val new=SubtitleLineLayout.lines(block)
            if(old.size!=new.size||old.indices.any{old[it].isBlank()!=new[it].isBlank()}||block.isBlank()||block.contains("[[FRAME_"))return null
            new.mapIndexed{j,line->if(old[j].isBlank())old[j]else line.trim()}.joinToString("\n")
        }
        return result
    }
}
