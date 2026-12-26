package com.jongseowon.frameeditor.media

/** Apple와 같은 음성 구간 25%, 시작 0.2초/종료 0.3초의 선형 램프.
 * 겹치는 음성은 합집합으로 처리하고, 구간 검색은 이진 탐색한다. */
internal class VoiceDucking(ranges:List<Pair<Double,Double>>) {
    private val spans:List<Pair<Double,Double>> = buildList {
        for(r in ranges.filter{it.first.isFinite()&&it.second.isFinite()&&it.second>it.first}.sortedBy{it.first}){
            val last=lastOrNull()
            if(last!=null&&r.first<=last.second){
                removeAt(lastIndex);add(last.first to maxOf(last.second,r.second))
            }else add(r)
        }
    }
    val isEmpty get()=spans.isEmpty()
    fun gainAt(time:Double):Double{
        if(!time.isFinite()||isEmpty)return 1.0
        var low=0;var high=spans.size
        while(low<high){val mid=(low+high) ushr 1;if(spans[mid].first<=time)low=mid+1 else high=mid}
        val past=spans.getOrNull(low-1)
        val next=spans.getOrNull(low)
        val release=if(past==null)1.0 else (.25+.75*((time-past.second)/.3).coerceIn(0.0,1.0))
        val attack=if(next==null)1.0 else (.25+.75*((next.first-time)/.2).coerceIn(0.0,1.0))
        return minOf(release,attack)
    }
}
