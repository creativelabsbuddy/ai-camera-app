import com.ankush.ai_camera.TileMerger
import java.io.File
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

// Offline harness: same global shift as NightMerge.addLoaded, then either
// the old global accumulate or TileMerger. Raw planes in/out.
fun proxy(y8: ByteArray, w: Int, h: Int, width: Int, height: Int): IntArray {
    val out = IntArray(width * height)
    for (py in 0 until height) {
        val sy = min(h - 1, (py * h) / height)
        for (px in 0 until width) {
            val sx = min(w - 1, (px * w) / width)
            val sx1 = min(w - 1, sx + 1); val sy1 = min(h - 1, sy + 1)
            out[py * width + px] = ((y8[sy * w + sx].toInt() and 255) + (y8[sy * w + sx1].toInt() and 255) +
                (y8[sy1 * w + sx].toInt() and 255) + (y8[sy1 * w + sx1].toInt() and 255)) / 4
        }
    }
    return out
}

fun sad(ref: IntArray, a: IntArray, width: Int, height: Int, dx: Int, dy: Int): Double {
    val mx = width / 10 + abs(dx); val my = height / 10 + abs(dy)
    var sum = 0L; var n = 0
    for (y in my until height - my) {
        val ro = y * width; val ao = (y + dy) * width + dx
        for (x in mx until width - mx) { sum += abs(ref[ro + x] - a[ao + x]); n++ }
    }
    return if (n == 0) 1e9 else sum.toDouble() / n
}

fun main(args: Array<String>) {
    val dir = File(args[0]); val mode = args[1]
    val meta = File(dir, "meta.txt").readText().trim().split(" ").map { it.toInt() }
    val (w, h, n) = meta
    val cw = (w + 1) / 2; val ch = (h + 1) / 2
    val sumY = ShortArray(w * h); val sumU = ShortArray(cw * ch); val sumV = ShortArray(cw * ch)
    if (mode == "sharpest") {
        val tm = TileMerger(w, h)
        var best = -1.0; var bi = -1
        val sc = ArrayList<String>()
        for (k in 0 until n) {
            val y8 = File(dir, "f${k}_y.raw").readBytes()
            val s = tm.sharpnessOf(y8)
            sc.add("%.3f".format(s))
            if (s > best) { best = s; bi = k }
        }
        println("sharpest=$bi scores=${sc.joinToString(",")}")
        return
    }
    val pw = 320; val ph = max(1, (320.0 * h / w).roundToInt())
    val sw = 160; val sh = max(1, (160.0 * h / w).roundToInt())
    var refP: IntArray? = null; var refS: IntArray? = null
    val tm = TileMerger(w, h)
    var used = 0
    var addNs = 0L
    val t0 = System.nanoTime()
    val log = StringBuilder()
    for (k in 0 until n) {
        val y8 = File(dir, "f${k}_y.raw").readBytes()
        val u8 = File(dir, "f${k}_u.raw").readBytes()
        val v8 = File(dir, "f${k}_v.raw").readBytes()
        val small = proxy(y8, w, h, sw, sh); val big = proxy(y8, w, h, pw, ph)
        var dx = 0; var dy = 0
        if (refP == null) {
            refP = big; refS = small
            if (mode == "tile") tm.setRef(y8, u8, v8)
        } else {
            var best = Double.MAX_VALUE; var bx = 0; var by = 0
            for (yy in -6..6) for (xx in -6..6) { val e = sad(refS!!, small, sw, sh, xx, yy); if (e < best) { best = e; bx = xx; by = yy } }
            best = Double.MAX_VALUE; var fx = bx * 2; var fy = by * 2; val cx = fx; val cy = fy
            for (yy in -2..2) for (xx in -2..2) { val e = sad(refP, big, pw, ph, cx + xx, cy + yy); if (e < best) { best = e; fx = cx + xx; fy = cy + yy } }
            if (best > 18.0) { log.append("f$k align_err\n"); continue }
            dx = (fx.toDouble() * w / pw).roundToInt(); dy = (fy.toDouble() * h / ph).roundToInt()
            if (mode == "tile") {
                val ta = System.nanoTime()
                val ok = tm.add(y8, u8, v8, dx, dy, sumY, sumU, sumV)
                addNs += System.nanoTime() - ta
                log.append("f$k global=($dx,$dy) ${tm.lastReason} ${(System.nanoTime() - ta) / 1000000}ms\n")
                if (ok) used++
                continue
            }
        }
        for (r in 0 until h) {
            val sr = min(h - 1, max(0, r + dy)) * w; val o = r * w
            for (c in 0 until w) { val sc = min(w - 1, max(0, c + dx)); sumY[o + c] = (sumY[o + c] + (y8[sr + sc].toInt() and 255)).toShort() }
        }
        val cdx = dx / 2; val cdy = dy / 2
        for (r in 0 until ch) {
            val sr = min(ch - 1, max(0, r + cdy)) * cw; val o = r * cw
            for (c in 0 until cw) { val sc = min(cw - 1, max(0, c + cdx))
                sumU[o + c] = (sumU[o + c] + (u8[sr + sc].toInt() and 255)).toShort()
                sumV[o + c] = (sumV[o + c] + (v8[sr + sc].toInt() and 255)).toShort() }
        }
        used++
        if (k > 0) log.append("f$k global=($dx,$dy) plain\n")
    }
    tm.close()
    val ms = (System.nanoTime() - t0) / 1e6
    val outY = ByteArray(w * h) { ((sumY[it].toInt() and 0xFFFF).toDouble() / used + 0.5).toInt().coerceIn(0, 255).toByte() }
    val outU = ByteArray(cw * ch) { ((sumU[it].toInt() and 0xFFFF).toDouble() / used + 0.5).toInt().coerceIn(0, 255).toByte() }
    val outV = ByteArray(cw * ch) { ((sumV[it].toInt() and 0xFFFF).toDouble() / used + 0.5).toInt().coerceIn(0, 255).toByte() }
    File(dir, "out_${mode}_y.raw").writeBytes(outY)
    File(dir, "out_${mode}_u.raw").writeBytes(outU)
    File(dir, "out_${mode}_v.raw").writeBytes(outV)
    println("mode=$mode used=$used/$n ms=${ms.roundToInt()} addMs=${addNs / 1000000} sigmaHalf=${"%.2f".format(tm.sigmaHalf)} phases=${tm.phaseNs.joinToString(",") { (it / 1000000).toString() }}")
    print(log)
}
