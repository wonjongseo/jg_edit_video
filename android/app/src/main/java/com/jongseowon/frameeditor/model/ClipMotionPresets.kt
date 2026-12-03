package com.jongseowon.frameeditor.model

import kotlin.math.*

/** UI 그래프와 실제 합성에서 동일한 시간 보간을 평가합니다. */
object ClipMotionCurves {
    val choices = listOf("linear" to "선형", "easeIn" to "가속", "easeOut" to "감속",
        "easeInOut" to "부드럽게", "hold" to "유지", "bounce" to "바운스",
        "elastic" to "탄성", "overshoot" to "오버슈트")

    fun cubicControls(id: String): List<Double>? = when (id) {
        "linear" -> listOf(1.0/3, 1.0/3, 2.0/3, 2.0/3)
        "easeIn" -> listOf(1.0/3, 0.0, 2.0/3, 1.0/3)
        "easeOut" -> listOf(1.0/3, 2.0/3, 2.0/3, 1.0)
        "easeInOut" -> listOf(1.0/3, 0.0, 2.0/3, 1.0)
        else -> if (!id.startsWith("bezier:")) null else id.removePrefix("bezier:").split(",")
            .mapNotNull { it.toDoubleOrNull() }.takeIf { it.size == 4 && it.all(Double::isFinite) }
            ?.mapIndexed { i, v -> if (i % 2 == 0) v.coerceIn(0.0, 1.0) else v.coerceIn(-1.0, 2.0) }
    }

    fun evaluator(id: String): (Double) -> Double {
        val controls = if (id.startsWith("bezier:")) cubicControls(id) else null
        return { raw -> evaluate(id,raw,controls) }
    }

    fun progress(id: String, raw: Double): Double = evaluate(id, raw, if (id.startsWith("bezier:")) cubicControls(id) else null)

    private fun evaluate(id: String, raw: Double, controls: List<Double>?): Double {
        val t = raw.coerceIn(0.0, 1.0)
        if (t == 0.0 || t == 1.0) return t
        controls?.let { p ->
            fun cubic(u: Double, a: Double, b: Double): Double {
                val v = 1-u
                return 3*v*v*u*a + 3*v*u*u*b + u*u*u
            }
            var lo = 0.0; var hi = 1.0
            repeat(18) { val mid = (lo+hi)/2; if (cubic(mid,p[0],p[2]) < t) lo = mid else hi = mid }
            return cubic((lo+hi)/2,p[1],p[3])
        }
        return when (id) {
            "easeIn" -> t*t
            "easeOut" -> 1-(1-t)*(1-t)
            "easeInOut" -> t*t*(3-2*t)
            "hold" -> 0.0
            "overshoot" -> (t-1).let { 1+2.70158*it*it*it+1.70158*it*it }
            "elastic" -> 2.0.pow(-10*t)*sin((t*10-.75)*2*PI/3)+1
            "bounce" -> {
                val n = 7.5625; val d = 2.75
                when {
                    t < 1/d -> n*t*t
                    t < 2/d -> (t-1.5/d).let { n*it*it+.75 }
                    t < 2.5/d -> (t-2.25/d).let { n*it*it+.9375 }
                    else -> (t-2.625/d).let { n*it*it+.984375 }
                }
            }
            else -> t
        }
    }
}

data class ClipAnimationSample(
    val x: Float = 0f, val y: Float = 0f, val scaleX: Float = 1f,
    val scaleY: Float = 1f, val rotation: Float = 0f, val gain: Float = 1f,
)

/** 이전 fade/zoom/방향 ID는 유지하고 새 프리셋을 실제 합성 변형으로 평가합니다. */
object ClipAnimationCatalog {
    fun usesGain(id: String) = id in setOf("fade","zoomOut","growOut","shrinkOut","pop","spin","spinOut","unfoldX","unfoldY","foldX","foldY")
    val starts = listOf("none" to "없음", "fade" to "서서히 등장", "zoom" to "줌 인 등장",
        "zoomOut" to "줌 아웃 등장", "left" to "왼쪽에서 등장", "right" to "오른쪽에서 등장",
        "down" to "아래에서 등장", "up" to "위에서 등장", "diagonalLeft" to "왼쪽 위에서 등장",
        "diagonalRight" to "오른쪽 아래에서 등장", "pop" to "팝 등장", "spin" to "회전 등장",
        "bounceIn" to "바운스 등장", "unfoldX" to "가로 펼치기", "unfoldY" to "세로 펼치기")
    val ends = listOf("none" to "없음", "fade" to "서서히 사라짐", "shrinkOut" to "축소 퇴장",
        "growOut" to "확대 퇴장", "left" to "왼쪽 퇴장", "right" to "오른쪽 퇴장",
        "up" to "위로 퇴장", "down" to "아래로 퇴장", "spinOut" to "회전 퇴장",
        "foldX" to "가로 접기", "foldY" to "세로 접기")
    val loops = listOf("none" to "없음", "pulse" to "두근", "breathe" to "호흡",
        "swayX" to "좌우 이동", "swayY" to "상하 이동", "shake" to "진동",
        "rock" to "좌우 회전", "float" to "부유", "jump" to "점프")

    fun sample(incoming: String, outgoing: String, loop: String, length: Double, duration: Double, seconds: Double): ClipAnimationSample {
        val span = minOf(length, duration/2).coerceAtLeast(.001)
        val from = (seconds/span).coerceIn(0.0,1.0).toFloat()
        val to = ((duration-seconds)/span).coerceIn(0.0,1.0).toFloat()
        var x = 0f; var y = 0f; var sx = 1f; var sy = 1f; var rotation = 0f; var gain = 1f
        fun scale(value: Float) { sx *= value; sy *= value }
        fun apply(kind: String, progress: Float) {
            val rest = 1-progress
            val ease = ClipMotionCurves.progress("easeInOut", progress.toDouble()).toFloat()
            val remaining = 1-ease
            when (kind) {
                "fade" -> gain *= progress
                "zoom" -> scale(.3f+.7f*progress)
                "zoomOut", "growOut" -> { scale(1+.45f*remaining); gain *= ease }
                "shrinkOut" -> { scale(1-.45f*remaining); gain *= ease }
                "left" -> x -= 2*rest
                "right" -> x += 2*rest
                "up" -> y += 2*rest
                "down" -> y -= 2*rest
                "diagonalLeft" -> { x -= 2*remaining; y += 2*remaining }
                "diagonalRight" -> { x += 2*remaining; y -= 2*remaining }
                "pop" -> { scale(.55f+.45f*ease + .12f*sin(PI*ease).toFloat()); gain *= ease }
                "spin" -> { rotation -= 90*remaining; scale(1-.35f*remaining); gain *= ease }
                "spinOut" -> { rotation += 90*remaining; scale(1-.35f*remaining); gain *= ease }
                "bounceIn" -> y += 2*(1-ClipMotionCurves.progress("bounce",progress.toDouble()).toFloat())
                "unfoldX", "foldX" -> { sx *= .25f+.75f*ease; gain *= ease }
                "unfoldY", "foldY" -> { sy *= .25f+.75f*ease; gain *= ease }
            }
        }
        apply(incoming,from); apply(outgoing,to)
        val phase = ((seconds/length.coerceAtLeast(.001)) % 1).coerceIn(0.0,1.0)
        val wave = sin(2*PI*phase).toFloat()
        val lift = ((1-cos(2*PI*phase))/2).toFloat()
        when (loop) {
            "pulse" -> scale(1+.13f*lift)
            "breathe" -> scale(1+.06f*lift)
            "swayX" -> x -= .09f*wave
            "swayY" -> y += .09f*wave
            "shake" -> x -= .036f*wave
            "rock" -> rotation -= 5*wave
            "float" -> { y += .05f*lift; rotation -= 2*lift }
            "jump" -> { y += .16f*lift; scale(1+.04f*lift) }
        }
        return ClipAnimationSample(x,y,sx,sy,rotation,gain)
    }
}
