package com.jongseowon.frameeditor.model

/** Standard RGB-first .cube 3D table, bounded to 64³ samples. No external references. */
internal data class CubeLut(val size:Int,val minimum:FloatArray,val maximum:FloatArray,val rgb:FloatArray){
    companion object{
        fun parse(source:Sequence<String>):CubeLut {
            var size=0
            var min=floatArrayOf(0f,0f,0f)
            var max=floatArrayOf(1f,1f,1f)
            var values=FloatArray(0)
            var offset=0
            for(raw in source){
                val line=raw.substringBefore('#').trim()
                if(line.isEmpty())continue
                require(line.length<=4096){"Invalid LUT line"}
                val parts=line.split(Regex("\\s+"))
                fun triple():FloatArray{
                    require(parts.size==4)
                    return FloatArray(3){i->parts[i+1].toFloat().also{require(it.isFinite())}}
                }
                when(parts[0]){
                    "TITLE"->Unit
                    "LUT_3D_SIZE"->{require(size==0&&parts.size==2);size=parts[1].toInt();require(size in 2..64);values=FloatArray(size*size*size*3)}
                    "DOMAIN_MIN"->{require(offset==0);min=triple()}
                    "DOMAIN_MAX"->{require(offset==0);max=triple()}
                    else->{
                        require(size>0&&parts.size==3&&offset+3<=values.size){"Unsupported or invalid 3D LUT"}
                        for(p in parts)values[offset++]=p.toFloat().also{require(it.isFinite())}.coerceIn(0f,1f)
                    }
                }
            }
            require(size>0&&offset==values.size&&min.indices.all{max[it]>min[it]&& (max[it]-min[it]).isFinite()}){"Incomplete 3D LUT"}
            return CubeLut(size,min,max,values)
        }
    }
}
