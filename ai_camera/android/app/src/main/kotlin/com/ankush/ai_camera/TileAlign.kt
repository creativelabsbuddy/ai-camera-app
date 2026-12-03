package com.ankush.ai_camera

import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt
import java.util.concurrent.ExecutionException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Future
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/**
 * v11.71 Night TILE alignment (pure Kotlin, no Android types → unit-testable
 * on the JVM). Used by [NightMerge] when `tileAlign` is on.
 *
 * For every frame after the reference (frame 0):
 *  1. sharpness gate: a frame clearly blurrier than the reference (motion
 *     blur; directional detail above the noise floor < 70 %) is dropped;
 *  2. per 32×32-px tile (8 px at 1/4 res → ±16 px coarse search around the
 *     global shift, then ±1 px at 1/2 res + sub-pixel parabola) the tile's
 *     own shift — so rotation / small parallax / local shake line up;
 *  3. a tile whose best match is still worse than the noise allows (moving
 *     object, occlusion) is REJECTED; a frame with < 50 % tiles matched is
 *     dropped entirely;
 *  4. per pixel: shift field bilinear between tile centres, bilinear sample,
 *     a ghost test on 3×3-smoothed half-res luma, and a feathered weight
 *     0..8 (0 at a rejected tile's border). A rejected / ghost pixel takes
 *     the REFERENCE pixel instead (sum += (w·frame + (8−w)·ref)/8), so every
 *     pixel keeps the same frame count and NightMerge.finish is unchanged.
 *
 * Proven offline first (python prototype + this code on synthetic bursts
 * made from real photos: no double edges, sharpness ≈ the static case).
 */
class TileMerger(private val w: Int, private val h: Int) {
    private val hw = max(1, w / 2)
    private val hh = max(1, h / 2)
    private val qw = max(1, w / 4)
    private val qh = max(1, h / 4)
    private val cw = (w + 1) / 2
    private val ch = (h + 1) / 2
    private val nx = max(1, hw / HT)
    private val ny = max(1, hh / HT)

    private var refY: ByteArray? = null
    private var refU: ByteArray? = null
    private var refV: ByteArray? = null
    private var refS: IntArray? = null // box3 of half-res luma ×36
    private var refQ: IntArray? = null // quarter-res luma ×16
    private var refSharp = 0.0
    var sigmaHalf = 0.0
        private set

    val hasRef: Boolean get() = refY != null

    /** Cumulative ns per phase: proxies, tile flow, weights, luma, chroma. */
    val phaseNs = LongArray(5)

    // Row-parallel work (a phone has 4–8 cores; the night worker waits).
    private val threads = min(4, max(1, Runtime.getRuntime().availableProcessors()))
    private var pool: ExecutorService? = null

    private fun parallel(n: Int, body: (Int, Int) -> Unit) {
        if (threads == 1 || n < 8) {
            body(0, n)
            return
        }
        val p = pool ?: ThreadPoolExecutor(
            threads, threads, 2, TimeUnit.SECONDS, LinkedBlockingQueue(),
        ) { r -> Thread(r, "tile-align").apply { isDaemon = true } }
            .apply { allowCoreThreadTimeOut(true) } // no leak if close() is missed
            .also { pool = it }
        val step = (n + threads - 1) / threads
        val fs = ArrayList<Future<*>>()
        var a = 0
        while (a < n) {
            val lo = a
            val hi = min(n, a + step)
            fs.add(p.submit { body(lo, hi) })
            a = hi
        }
        for (f in fs) {
            try {
                f.get()
            } catch (e: ExecutionException) {
                throw e.cause ?: e // e.g. OutOfMemoryError → caller's fallback
            }
        }
    }

    /** Stops the worker threads (call once the merge is finished). */
    fun close() {
        pool?.shutdown()
        pool = null
    }

    /** Last frame's matched tile fraction (−1 = blurry / dropped before). */
    var lastFrac = 0.0
        private set
    var lastReason = ""
        private set

    fun setRef(y8: ByteArray, u8: ByteArray, v8: ByteArray) {
        refY = y8.copyOf()
        refU = u8.copyOf()
        refV = v8.copyOf()
        val hs = halfSum(y8)
        val s = box3(hs, hw, hh)
        refS = s
        refQ = quarterSum(y8)
        refSharp = sharpness(s)
        sigmaHalf = noiseSigma(hs, s)
    }

    /** Directional sharpness of a frame (the blur-gate measure), used to
     *  pick the sharpest frame of a burst (Pro Night). */
    fun sharpnessOf(y8: ByteArray): Double = sharpness(box3(halfSum(y8), hw, hh))

    // ---- proxies -----------------------------------------------------------
    /** 2×2 sums (luma ×4). */
    private fun halfSum(y: ByteArray): IntArray {
        val out = IntArray(hw * hh)
        for (r in 0 until hh) {
            val a = (2 * r) * w
            val b = min(h - 1, 2 * r + 1) * w
            for (c in 0 until hw) {
                val x0 = 2 * c
                val x1 = min(w - 1, x0 + 1)
                out[r * hw + c] = (y[a + x0].toInt() and 255) + (y[a + x1].toInt() and 255) +
                    (y[b + x0].toInt() and 255) + (y[b + x1].toInt() and 255)
            }
        }
        return out
    }

    /** 4×4 sums (luma ×16). */
    private fun quarterSum(y: ByteArray): IntArray {
        val out = IntArray(qw * qh)
        for (r in 0 until qh) {
            for (c in 0 until qw) {
                var s = 0
                for (j in 0 until 4) {
                    val o = min(h - 1, 4 * r + j) * w
                    for (i in 0 until 4) s += y[o + min(w - 1, 4 * c + i)].toInt() and 255
                }
                out[r * qw + c] = s
            }
        }
        return out
    }

    /** 3×3 box sum, clamped borders (input ×4 → output ×36). */
    private fun box3(a: IntArray, aw: Int, ah: Int): IntArray {
        val tmp = IntArray(aw * ah)
        for (r in 0 until ah) {
            val o = r * aw
            for (c in 0 until aw) {
                tmp[o + c] = a[o + max(0, c - 1)] + a[o + c] + a[o + min(aw - 1, c + 1)]
            }
        }
        val out = IntArray(aw * ah)
        for (r in 0 until ah) {
            val up = max(0, r - 1) * aw
            val o = r * aw
            val dn = min(ah - 1, r + 1) * aw
            for (c in 0 until aw) out[o + c] = tmp[up + c] + tmp[o + c] + tmp[dn + c]
        }
        return out
    }

    /** Noise sigma of the half-res luma: residual to its 3×3 mean in the
     *  flattest 30 % (robust MAD). Luma units. */
    private fun noiseSigma(hs: IntArray, s: IntArray): Double {
        val n = hw * hh
        val grad = IntArray(n)
        val ghist = IntArray(4096)
        for (r in 1 until hh - 1) for (c in 1 until hw - 1) {
            val i = r * hw + c
            val g = min(4095, (abs(s[i + 1] - s[i - 1]) + abs(s[i + hw] - s[i - hw])) / 36)
            grad[i] = g
            ghist[g]++
        }
        val total = (hw - 2).toLong() * (hh - 2)
        if (total <= 0) return 2.0
        var acc = 0L
        var gt = 0
        for (b in 0 until 4096) {
            acc += ghist[b]
            if (acc >= total * 0.3) { gt = b; break }
        }
        val rhist = IntArray(2048) // |residual| in 1/8 luma
        var cnt = 0L
        for (r in 1 until hh - 1) for (c in 1 until hw - 1) {
            val i = r * hw + c
            if (grad[i] > gt) continue
            // pixel (×4) − 3×3 mean (×36/9 = ×4) → ×4 units → ×2 = 1/8 luma
            val res = abs(hs[i] * 9 - s[i]) * 2 / 9
            rhist[min(2047, res)]++
            cnt++
        }
        if (cnt == 0L) return 2.0
        acc = 0L
        var med = 0
        for (b in 0 until 2048) {
            acc += rhist[b]
            if (acc >= cnt / 2) { med = b; break }
        }
        return max(0.5, med / 8.0 * 1.4826 / sqrt(8.0 / 9.0))
    }

    /** Directional detail above the noise floor (min of x / y) on the
     *  smoothed half-res luma; motion blur kills one direction. */
    private fun sharpness(s: IntArray): Double {
        val b = 8
        val bw = hw / b
        val bh = hh / b
        if (bw < 2 || bh < 2) return 1.0
        val bx = DoubleArray(bw * bh)
        val by = DoubleArray(bw * bh)
        for (j in 0 until bh) for (i in 0 until bw) {
            var sx = 0L
            var sy = 0L
            for (y in j * b until j * b + b) {
                val o = y * hw
                val yn = min(hh - 1, y + 1) * hw
                for (x in i * b until i * b + b) {
                    sx += abs(s[o + min(hw - 1, x + 1)] - s[o + x])
                    sy += abs(s[yn + x] - s[o + x])
                }
            }
            bx[j * bw + i] = sx / 36.0 / (b * b)
            by[j * bw + i] = sy / 36.0 / (b * b)
        }
        val tot = DoubleArray(bw * bh) { bx[it] + by[it] }
        val sorted = tot.sortedArray()
        val lo = sorted[(sorted.size * 0.2).toInt().coerceAtMost(sorted.size - 1)]
        val hi = sorted[(sorted.size * 0.8).toInt().coerceAtMost(sorted.size - 1)]
        var fx = 0.0; var fy = 0.0; var fn = 0
        var tx = 0.0; var ty = 0.0; var tn = 0
        for (k in tot.indices) {
            if (tot[k] <= lo) { fx += bx[k]; fy += by[k]; fn++ }
            if (tot[k] >= hi) { tx += bx[k]; ty += by[k]; tn++ }
        }
        if (fn == 0 || tn == 0) return 1.0
        val ex = tx / tn - fx / fn
        val ey = ty / tn - fy / fn
        return max(1e-6, min(ex, ey))
    }

    // ---- per-tile flow -----------------------------------------------------
    private fun sadTile(ref: IntArray, a: IntArray, aw: Int, ah: Int,
                        x0: Int, y0: Int, t: Int, dx: Int, dy: Int,
                        limit: Long = Long.MAX_VALUE): Long {
        var s = 0L
        val inside = x0 + dx >= 0 && x0 + dx + t <= aw
        for (y in y0 until y0 + t) {
            val ro = y * aw
            val sy = min(ah - 1, max(0, y + dy)) * aw
            if (inside) {
                val so = sy + dx
                var r = 0
                for (x in x0 until x0 + t) r += abs(ref[ro + x] - a[so + x])
                s += r
            } else {
                for (x in x0 until x0 + t) {
                    s += abs(ref[ro + x] - a[sy + min(aw - 1, max(0, x + dx))])
                }
            }
            if (s >= limit) return s
        }
        return s
    }

    private fun parabola(a: Double, b: Double, c: Double): Double {
        val d = a - 2 * b + c
        return if (d > 1e-9) (0.5 * (a - c) / d).coerceIn(-0.5, 0.5) else 0.0
    }

    /**
     * Adds one frame (scratch planes) to [sumY]/[sumU]/[sumV] with tile
     * alignment around the global shift ([gdx], [gdy], full-res px).
     * Returns false when the frame is dropped (blurry / mostly unmatched).
     */
    fun add(
        y8: ByteArray, u8: ByteArray, v8: ByteArray, gdx: Int, gdy: Int,
        sumY: ShortArray, sumU: ShortArray, sumV: ShortArray,
    ): Boolean {
        val rY = refY ?: return false
        val rU = refU!!
        val rV = refV!!
        val rS = refS!!
        val rQ = refQ!!
        var tp = System.nanoTime()
        fun mark(i: Int) { val n = System.nanoTime(); phaseNs[i] += n - tp; tp = n }
        val fS = box3(halfSum(y8), hw, hh)
        val sh = sharpness(fS)
        if (sh < MIN_SHARP * refSharp) {
            lastFrac = -1.0
            lastReason = "blurry ${"%.2f".format(sh / max(1e-9, refSharp))}"
            return false
        }
        val fQ = quarterSum(y8)
        // flow per tile (half-res px) + acceptance
        val flowX = DoubleArray(nx * ny)
        val flowY = DoubleArray(nx * ny)
        val ok = DoubleArray(nx * ny)
        val base = 0.798 * sqrt(2.0) * sigmaHalf / 3.0
        val qt = HT / 2
        mark(0)
        parallel(ny) { tyA, tyB -> for (ty in tyA until tyB) for (tx in 0 until nx) {
            // coarse: quarter res, ±QSEARCH around the global shift
            val qcx = Math.round(gdx / 4.0).toInt()
            val qcy = Math.round(gdy / 4.0).toInt()
            var best = Long.MAX_VALUE
            var bqx = qcx
            var bqy = qcy
            val qx0 = min(qw - qt, tx * qt)
            val qy0 = min(qh - qt, ty * qt)
            if (qx0 >= 0 && qy0 >= 0) {
                for (dy in -QSEARCH..QSEARCH) for (dx in -QSEARCH..QSEARCH) {
                    val e = sadTile(rQ, fQ, qw, qh, qx0, qy0, qt, qcx + dx, qcy + dy, best)
                    if (e < best) { best = e; bqx = qcx + dx; bqy = qcy + dy }
                }
            }
            // fine: half res, ±1 around 2× coarse, + sub-pixel
            val x0 = tx * HT
            val y0 = ty * HT
            val e = Array(3) { LongArray(3) }
            var bi = 1
            var bj = 1
            var be = Long.MAX_VALUE
            for (j in 0..2) for (i in 0..2) {
                val v = sadTile(rS, fS, hw, hh, x0, y0, HT, 2 * bqx + i - 1, 2 * bqy + j - 1)
                e[j][i] = v
                if (v < be) { be = v; bi = i; bj = j }
            }
            var cx = (2 * bqx + bi - 1).toDouble()
            var cy = (2 * bqy + bj - 1).toDouble()
            if (bi == 1) cx += parabola(e[1][0].toDouble(), e[1][1].toDouble(), e[1][2].toDouble())
            if (bj == 1) cy += parabola(e[0][1].toDouble(), e[1][1].toDouble(), e[2][1].toDouble())
            val k = ty * nx + tx
            flowX[k] = cx
            flowY[k] = cy
            val err = be.toDouble() / 36.0 / (HT * HT)
            // texture slack: mean |central gradient| of the ref tile
            var tex = 0L
            var tn = 0
            for (y in max(1, y0) until min(hh - 1, y0 + HT)) {
                val o = y * hw
                for (x in max(1, x0) until min(hw - 1, x0 + HT)) {
                    tex += abs(rS[o + x + 1] - rS[o + x - 1]) + abs(rS[o + x + hw] - rS[o + x - hw])
                    tn++
                }
            }
            val texL = if (tn == 0) 0.0 else tex / 72.0 / tn // /2 (central) /36
            if (err <= ACCEPT_K * base + TEX_SLACK * texL) ok[k] = 1.0
        } }
        val good = ok.count { it > 0.5 }
        lastFrac = good.toDouble() / (nx * ny)
        if (lastFrac < MIN_TILES) {
            lastReason = "unmatched ${"%.2f".format(lastFrac)}"
            return false
        }
        lastReason = "ok ${"%.2f".format(lastFrac)}"
        // per half-res pixel weight 0..8 (feathered tiles × ghost test)
        val a = sqrt(2.0) * sigmaHalf + 3.0
        val b = 2 * a + 4
        mark(1)
        val wmap = ByteArray(hw * hh)
        val hgx0 = IntArray(hw)
        val hgxw = DoubleArray(hw)
        for (hx in 0 until hw) {
            val g = ((hx - HT / 2.0 + 0.5) / HT).coerceIn(0.0, (nx - 1).toDouble())
            hgx0[hx] = min(max(0, nx - 2), floor(g).toInt())
            hgxw[hx] = g - hgx0[hx]
        }
        parallel(hh) { hyA, hyB ->
            val rOk = DoubleArray(nx)
            val rFx = DoubleArray(nx)
            val rFy = DoubleArray(nx)
            for (hy in hyA until hyB) {
                val g = ((hy - HT / 2.0 + 0.5) / HT).coerceIn(0.0, (ny - 1).toDouble())
                val ty0 = min(max(0, ny - 2), floor(g).toInt())
                val ty1 = min(ny - 1, ty0 + 1)
                val wy = g - ty0
                for (t in 0 until nx) {
                    rOk[t] = ok[ty0 * nx + t] * (1 - wy) + ok[ty1 * nx + t] * wy
                    rFx[t] = flowX[ty0 * nx + t] * (1 - wy) + flowX[ty1 * nx + t] * wy
                    rFy[t] = flowY[ty0 * nx + t] * (1 - wy) + flowY[ty1 * nx + t] * wy
                }
                for (hx in 0 until hw) {
                    val t0 = hgx0[hx]
                    val t1 = min(nx - 1, t0 + 1)
                    val wx = hgxw[hx]
                    val okv = rOk[t0] * (1 - wx) + rOk[t1] * wx
                    var wt = (2 * okv - 1).coerceIn(0.0, 1.0)
                    if (wt <= 0.0) continue
                    val fx = rFx[t0] * (1 - wx) + rFx[t1] * wx
                    val fy = rFy[t0] * (1 - wx) + rFy[t1] * wx
                    val sv = sample(fS, hw, hh, hx + fx, hy + fy)
                    val d = abs(sv - rS[hy * hw + hx]) / 36.0
                    wt *= ((b - d) / (b - a)).coerceIn(0.0, 1.0)
                    wmap[hy * hw + hx] = floor(wt * 8 + 1e-4).toInt().toByte()
                }
            }
        }
        mark(2)
        // full-res luma
        val gx0 = IntArray(w)
        val gxw = DoubleArray(w)
        for (x in 0 until w) {
            val g = ((x - FT / 2.0 + 0.5) / FT).coerceIn(0.0, (nx - 1).toDouble())
            gx0[x] = min(nx - 2, floor(g).toInt()).coerceAtLeast(0)
            gxw[x] = g - gx0[x]
        }
        parallel(h) { yA, yB ->
            val rowFx = DoubleArray(nx)
            val rowFy = DoubleArray(nx)
            for (y in yA until yB) {
                val g = ((y - FT / 2.0 + 0.5) / FT).coerceIn(0.0, (ny - 1).toDouble())
                val ty0 = min(ny - 2, floor(g).toInt()).coerceAtLeast(0)
                val wy = g - ty0
                val ty1 = min(ny - 1, ty0 + 1)
                for (t in 0 until nx) {
                    rowFx[t] = 2 * (flowX[ty0 * nx + t] * (1 - wy) + flowX[ty1 * nx + t] * wy)
                    rowFy[t] = 2 * (flowY[ty0 * nx + t] * (1 - wy) + flowY[ty1 * nx + t] * wy)
                }
                val wrow = min(hh - 1, y / 2) * hw
                val o = y * w
                val maxX = (w - 1) * 256
                val maxY = (h - 1) * 256
                for (x in 0 until w) {
                    val wq = wmap[wrow + min(hw - 1, x / 2)].toInt()
                    val refv = rY[o + x].toInt() and 255
                    val v = if (wq == 0) {
                        refv
                    } else {
                        val t0 = gx0[x]
                        val t1 = min(nx - 1, t0 + 1)
                        val wx = gxw[x]
                        val fx = rowFx[t0] * (1 - wx) + rowFx[t1] * wx
                        val fy = rowFy[t0] * (1 - wx) + rowFy[t1] * wx
                        // fixed-point (1/256 px) bilinear sample
                        val sx = ((x + fx) * 256).toInt().coerceIn(0, maxX)
                        val sy = ((y + fy) * 256).toInt().coerceIn(0, maxY)
                        val x0 = sx shr 8
                        val y0 = sy shr 8
                        val ax = sx and 255
                        val ay = sy and 255
                        val x1 = min(w - 1, x0 + 1)
                        val r0 = y0 * w
                        val r1 = min(h - 1, y0 + 1) * w
                        val top = (y8[r0 + x0].toInt() and 255) * (256 - ax) + (y8[r0 + x1].toInt() and 255) * ax
                        val bot = (y8[r1 + x0].toInt() and 255) * (256 - ax) + (y8[r1 + x1].toInt() and 255) * ax
                        val sv = (top * (256 - ay) + bot * ay + 32768) shr 16
                        (wq * sv + (8 - wq) * refv + 4) shr 3
                    }
                    sumY[o + x] = (sumY[o + x] + v).toShort()
                }
            }
        }
        mark(3)
        // chroma (half res = the weight map's grid)
        parallel(ch) { cyA, cyB ->
            val rFx = DoubleArray(nx)
            val rFy = DoubleArray(nx)
            val maxX = (cw - 1) * 256
            val maxY = (ch - 1) * 256
            for (cy in cyA until cyB) {
                val y = 2 * cy
                val g = ((y - FT / 2.0 + 0.5) / FT).coerceIn(0.0, (ny - 1).toDouble())
                val ty0 = min(ny - 2, floor(g).toInt()).coerceAtLeast(0)
                val wy = g - ty0
                val ty1 = min(ny - 1, ty0 + 1)
                for (t in 0 until nx) {
                    rFx[t] = flowX[ty0 * nx + t] * (1 - wy) + flowX[ty1 * nx + t] * wy
                    rFy[t] = flowY[ty0 * nx + t] * (1 - wy) + flowY[ty1 * nx + t] * wy
                }
                val wrow = min(hh - 1, cy) * hw
                val o = cy * cw
                for (cx in 0 until cw) {
                    val wq = wmap[wrow + min(hw - 1, cx)].toInt()
                    val ru = rU[o + cx].toInt() and 255
                    val rv = rV[o + cx].toInt() and 255
                    if (wq == 0) {
                        sumU[o + cx] = (sumU[o + cx] + ru).toShort()
                        sumV[o + cx] = (sumV[o + cx] + rv).toShort()
                        continue
                    }
                    val x = min(w - 1, 2 * cx)
                    val t0 = gx0[x]
                    val t1 = min(nx - 1, t0 + 1)
                    val wx = gxw[x]
                    val fx = rFx[t0] * (1 - wx) + rFx[t1] * wx // full flow / 2
                    val fy = rFy[t0] * (1 - wx) + rFy[t1] * wx
                    val sx = ((cx + fx) * 256).toInt().coerceIn(0, maxX)
                    val sy = ((cy + fy) * 256).toInt().coerceIn(0, maxY)
                    val x0 = sx shr 8
                    val y0 = sy shr 8
                    val ax = sx and 255
                    val ay = sy and 255
                    val x1 = min(cw - 1, x0 + 1)
                    val r0 = y0 * cw
                    val r1 = min(ch - 1, y0 + 1) * cw
                    val tu = (u8[r0 + x0].toInt() and 255) * (256 - ax) + (u8[r0 + x1].toInt() and 255) * ax
                    val bu = (u8[r1 + x0].toInt() and 255) * (256 - ax) + (u8[r1 + x1].toInt() and 255) * ax
                    val tv = (v8[r0 + x0].toInt() and 255) * (256 - ax) + (v8[r0 + x1].toInt() and 255) * ax
                    val bv = (v8[r1 + x0].toInt() and 255) * (256 - ax) + (v8[r1 + x1].toInt() and 255) * ax
                    val su = (tu * (256 - ay) + bu * ay + 128) shr 8 // ×256
                    val sv = (tv * (256 - ay) + bv * ay + 128) shr 8
                    sumU[o + cx] = (sumU[o + cx] + ((wq * su + (8 - wq) * ru * 256 + 1024) shr 11)).toShort()
                    sumV[o + cx] = (sumV[o + cx] + ((wq * sv + (8 - wq) * rv * 256 + 1024) shr 11)).toShort()
                }
            }
        }
        mark(4)
        return true
    }

    private fun sample(a: IntArray, aw: Int, ah: Int, x: Double, y: Double): Double {
        val xc = x.coerceIn(0.0, aw - 1.0)
        val yc = y.coerceIn(0.0, ah - 1.0)
        val x0 = floor(xc).toInt()
        val y0 = floor(yc).toInt()
        val x1 = min(aw - 1, x0 + 1)
        val y1 = min(ah - 1, y0 + 1)
        val fx = xc - x0
        val fy = yc - y0
        val t = a[y0 * aw + x0] * (1 - fx) + a[y0 * aw + x1] * fx
        val u = a[y1 * aw + x0] * (1 - fx) + a[y1 * aw + x1] * fx
        return t * (1 - fy) + u * fy
    }

    companion object {
        const val HT = 16 // tile side at half res (32 px full res)
        const val FT = 32
        const val QSEARCH = 4 // ±4 quarter px = ±16 full-res px around global
        const val ACCEPT_K = 2.5
        const val TEX_SLACK = 0.06
        const val MIN_TILES = 0.5
        const val MIN_SHARP = 0.7
    }
}
