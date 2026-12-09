package com.ankush.ai_camera

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.SystemClock
import android.util.Log
import org.tensorflow.lite.Interpreter
import org.tensorflow.lite.gpu.CompatibilityList
import org.tensorflow.lite.gpu.GpuDelegate
import org.tensorflow.lite.nnapi.NnApiDelegate
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.MappedByteBuffer
import java.nio.channels.FileChannel

/**
 * v11.71 "Basic HD (test)": free on-device pipeline, native half.
 *  - decode: JPEG -> upright RGBA raw file (native resolution, never
 *    downscaled) + a ≤1280 px proxy for the Auto Tone stats.
 *  - finish: realesr-general-x4v3 (BSD-3) 2x on TFLite (GPU delegate ->
 *    NNAPI -> CPU/XNNPACK), tiled, then JPEG q95. Or plain JPEG q95 when
 *    x4v3 is skipped. No network, no server.
 * Model: assets/x4v3_2x_t320.tflite, input [1,320,320,3] RGB 0..1, output
 * [1,640,640,3] (SRVGG 4x + the cv2 INTER_LANCZOS4 /2 built into the graph).
 */
object BasicHd {
    const val TAG = "BasicHD"
    private const val MODEL = "x4v3_2x_t320.tflite"
    private const val T = 320
    private const val PAD = 12
    private const val CORE = T - 2 * PAD

    fun decode(src: String, outDir: String, proxyLong: Int): Map<String, Any?> {
        val t0 = SystemClock.elapsedRealtime()
        val opts = BitmapFactory.Options().apply {
            inPreferredConfig = Bitmap.Config.ARGB_8888
            inMutable = false
        }
        var bmp = BitmapFactory.decodeFile(src, opts) ?: error("cannot decode $src")
        val rot = try {
            when (ExifInterface(src).getAttributeInt(
                ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL,
            )) {
                ExifInterface.ORIENTATION_ROTATE_90 -> 90
                ExifInterface.ORIENTATION_ROTATE_180 -> 180
                ExifInterface.ORIENTATION_ROTATE_270 -> 270
                else -> 0
            }
        } catch (_: Throwable) { 0 }
        if (rot != 0) {
            val m = Matrix().apply { postRotate(rot.toFloat()) }
            val r = Bitmap.createBitmap(bmp, 0, 0, bmp.width, bmp.height, m, false)
            if (r !== bmp) bmp.recycle()
            bmp = r
        }
        val w = bmp.width
        val h = bmp.height
        File(outDir).mkdirs()
        val raw = File(outDir, "bhd_in_${System.nanoTime()}.rgba")
        writeRgba(bmp, raw)
        val long = maxOf(w, h)
        val s = if (long > proxyLong) proxyLong.toDouble() / long else 1.0
        val pw = Math.round(w * s).toInt().coerceAtLeast(1)
        val ph = Math.round(h * s).toInt().coerceAtLeast(1)
        val proxyBmp = if (s < 1.0) Bitmap.createScaledBitmap(bmp, pw, ph, true) else bmp
        val proxy = File(outDir, "bhd_proxy_${System.nanoTime()}.rgba")
        writeRgba(proxyBmp, proxy)
        if (proxyBmp !== bmp) proxyBmp.recycle()
        bmp.recycle()
        val ms = SystemClock.elapsedRealtime() - t0
        Log.i(TAG, "decode ${w}x$h rot=$rot proxy=${pw}x$ph ${ms}ms")
        return hashMapOf(
            "width" to w, "height" to h, "raw" to raw.path,
            "proxyWidth" to pw, "proxyHeight" to ph, "proxy" to proxy.path,
            "rotation" to rot, "ms" to ms.toInt(),
        )
    }

    private fun writeRgba(b: Bitmap, f: File) {
        val buf = ByteBuffer.allocateDirect(b.byteCount)
        b.copyPixelsToBuffer(buf)
        buf.rewind()
        FileOutputStream(f).channel.use { ch -> while (buf.hasRemaining()) ch.write(buf) }
    }

    private fun mapRaw(path: String): MappedByteBuffer =
        RandomAccessFile(path, "r").use { it.channel.map(FileChannel.MapMode.READ_ONLY, 0, it.length()) }

    /** Plain JPEG q95 of the RGBA raw at its own size (x4v3 skipped). */
    private fun rawToBitmap(path: String, w: Int, h: Int): Bitmap {
        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        bmp.copyPixelsFromBuffer(mapRaw(path))
        return bmp
    }

    private fun saveJpeg(bmp: Bitmap, out: String, quality: Int) {
        File(out).parentFile?.mkdirs()
        BufferedOutputStream(FileOutputStream(out), 1 shl 20).use {
            check(bmp.compress(Bitmap.CompressFormat.JPEG, quality, it)) { "JPEG encode failed" }
        }
    }

    private fun loadModel(ctx: Context): ByteBuffer {
        val fd = ctx.assets.openFd(MODEL)
        FileInputStream(fd.fileDescriptor).use { s ->
            return s.channel.map(FileChannel.MapMode.READ_ONLY, fd.startOffset, fd.declaredLength)
        }
    }

    private class Engine(val interp: Interpreter, val backend: String, val closers: List<AutoCloseable>) {
        fun close() {
            try { interp.close() } catch (_: Throwable) {}
            for (c in closers) try { c.close() } catch (_: Throwable) {}
        }
    }

    private fun makeEngine(model: ByteBuffer, which: String): Engine {
        when (which) {
            "gpu" -> {
                val compat = CompatibilityList()
                check(compat.isDelegateSupportedOnThisDevice) { "GPU delegate not supported on this device" }
                val o = compat.bestOptionsForThisDevice
                o.setPrecisionLossAllowed(true)
                o.setInferencePreference(GpuDelegate.Options.INFERENCE_PREFERENCE_SUSTAINED_SPEED)
                val d = GpuDelegate(o)
                return try {
                    Engine(Interpreter(model, Interpreter.Options().addDelegate(d)), "GPU", listOf(d))
                } catch (t: Throwable) { d.close(); throw t }
            }
            "nnapi" -> {
                val nn = NnApiDelegate(NnApiDelegate.Options().setAllowFp16(true)
                    .setExecutionPreference(NnApiDelegate.Options.EXECUTION_PREFERENCE_SUSTAINED_SPEED))
                return try {
                    Engine(Interpreter(model, Interpreter.Options().addDelegate(nn)), "NNAPI", listOf(nn))
                } catch (t: Throwable) { nn.close(); throw t }
            }
            else -> {
                val threads = Runtime.getRuntime().availableProcessors().coerceIn(1, 4)
                val o = Interpreter.Options().setNumThreads(threads).setUseXNNPACK(true)
                return Engine(Interpreter(model, o), "CPU (XNNPACK, $threads threads)", emptyList())
            }
        }
    }

    /**
     * x4v3 2x (or skip) + JPEG. [backend]: auto | gpu | nnapi | cpu.
     * [progress] is called with (done, total) tiles.
     */
    fun finish(
        ctx: Context,
        rawPath: String, w: Int, h: Int, out: String, quality: Int,
        skipX4v3: Boolean, backend: String,
        progress: (Int, Int) -> Unit,
    ): Map<String, Any?> {
        val res = hashMapOf<String, Any?>()
        if (skipX4v3) {
            val t0 = SystemClock.elapsedRealtime()
            val bmp = rawToBitmap(rawPath, w, h)
            saveJpeg(bmp, out, quality)
            bmp.recycle()
            val ms = SystemClock.elapsedRealtime() - t0
            Log.i(TAG, "save (no x4v3) ${w}x$h q$quality ${ms}ms")
            res["backend"] = "skipped"
            res["x4v3Ms"] = 0
            res["saveMs"] = ms.toInt()
            res["outWidth"] = w
            res["outHeight"] = h
            res["out"] = out
            return res
        }
        val src = mapRaw(rawPath)
        val ow = w * 2
        val oh = h * 2
        val dst = Bitmap.createBitmap(ow, oh, Bitmap.Config.ARGB_8888)
        val model = loadModel(ctx)
        val order = when (backend) {
            "gpu" -> listOf("gpu")
            "nnapi" -> listOf("nnapi")
            "cpu" -> listOf("cpu")
            else -> listOf("gpu", "nnapi", "cpu")
        }
        val inBuf = ByteBuffer.allocateDirect(T * T * 3 * 4).order(ByteOrder.nativeOrder())
        val outBuf = ByteBuffer.allocateDirect(4 * T * T * 3 * 4).order(ByteOrder.nativeOrder())
        val inArr = FloatArray(T * T * 3)
        val outArr = FloatArray(4 * T * T * 3)
        val tilesX = (w + CORE - 1) / CORE
        val tilesY = (h + CORE - 1) / CORE
        val total = tilesX * tilesY
        val errors = ArrayList<String>()
        val tInit = SystemClock.elapsedRealtime()
        var engine: Engine? = null
        var firstTileMs = 0L
        // Pick the first backend that builds AND runs a tile with sane output.
        for (b in order) {
            try {
                val e = makeEngine(model, b)
                fillTile(src, w, h, -PAD, -PAD, inArr, inBuf)
                val tf = SystemClock.elapsedRealtime()
                outBuf.rewind()
                e.interp.run(inBuf, outBuf)
                firstTileMs = SystemClock.elapsedRealtime() - tf
                outBuf.rewind()
                outBuf.asFloatBuffer().get(outArr)
                var bad = false
                for (i in 0 until outArr.size step 997) if (outArr[i].isNaN()) { bad = true; break }
                if (bad) { e.close(); errors.add("$b: NaN output"); continue }
                engine = e
                break
            } catch (t: Throwable) {
                errors.add("$b: ${t.javaClass.simpleName}: ${t.message}")
                Log.w(TAG, "x4v3 backend $b failed: $t")
            }
        }
        val eng = engine ?: run { dst.recycle(); error("no x4v3 backend: ${errors.joinToString("; ")}") }
        val initMs = SystemClock.elapsedRealtime() - tInit - firstTileMs
        Log.i(TAG, "x4v3 backend=${eng.backend} init=${initMs}ms tiles=${tilesX}x$tilesY tile=$T pad=$PAD")
        val tRun = SystemClock.elapsedRealtime()
        val pix = IntArray(2 * CORE * 2 * CORE)
        var done = 0
        try {
            for (ty in 0 until tilesY) {
                for (tx in 0 until tilesX) {
                    val cx0 = tx * CORE
                    val cy0 = ty * CORE
                    val cw = minOf(CORE, w - cx0)
                    val ch = minOf(CORE, h - cy0)
                    if (!(tx == 0 && ty == 0)) {
                        fillTile(src, w, h, cx0 - PAD, cy0 - PAD, inArr, inBuf)
                        outBuf.rewind()
                        eng.interp.run(inBuf, outBuf)
                        outBuf.rewind()
                        outBuf.asFloatBuffer().get(outArr)
                    }
                    // core in tile coords starts at PAD → output at 2*PAD.
                    val ow2 = 2 * cw
                    val oh2 = 2 * ch
                    var k = 0
                    for (yy in 0 until oh2) {
                        var o = ((2 * PAD + yy) * 2 * T + 2 * PAD) * 3
                        for (xx in 0 until ow2) {
                            val r = q(outArr[o]); val g = q(outArr[o + 1]); val b = q(outArr[o + 2])
                            pix[k++] = (0xFF shl 24) or (r shl 16) or (g shl 8) or b
                            o += 3
                        }
                    }
                    dst.setPixels(pix, 0, ow2, 2 * cx0, 2 * cy0, ow2, oh2)
                    done++
                    if (done % 4 == 0 || done == total) progress(done, total)
                }
            }
        } finally {
            eng.close()
        }
        val x4Ms = SystemClock.elapsedRealtime() - tRun + firstTileMs
        val t1 = SystemClock.elapsedRealtime()
        saveJpeg(dst, out, quality)
        dst.recycle()
        val saveMs = SystemClock.elapsedRealtime() - t1
        Log.i(TAG, "x4v3 ${w}x$h -> ${ow}x$oh backend=${eng.backend} ${x4Ms}ms (+init ${initMs}ms) save q$quality ${saveMs}ms")
        res["backend"] = eng.backend
        res["fallbacks"] = errors
        res["x4v3Ms"] = x4Ms.toInt()
        res["x4v3InitMs"] = initMs.toInt()
        res["saveMs"] = saveMs.toInt()
        res["tiles"] = total
        res["outWidth"] = ow
        res["outHeight"] = oh
        res["out"] = out
        return res
    }

    private fun q(v: Float): Int {
        val x = (v * 255f + 0.5f).toInt()
        return if (x < 0) 0 else if (x > 255) 255 else x
    }

    /** Tile at input (x0,y0) (may be negative / past the edge: edge pixels repeat). */
    private fun fillTile(src: ByteBuffer, w: Int, h: Int, x0: Int, y0: Int, a: FloatArray, buf: ByteBuffer) {
        var k = 0
        val inv = 1f / 255f
        for (y in 0 until T) {
            val sy = (y0 + y).coerceIn(0, h - 1)
            val row = sy * w
            for (x in 0 until T) {
                val sx = (x0 + x).coerceIn(0, w - 1)
                val p = (row + sx) * 4
                a[k++] = (src.get(p).toInt() and 0xFF) * inv
                a[k++] = (src.get(p + 1).toInt() and 0xFF) * inv
                a[k++] = (src.get(p + 2).toInt() and 0xFF) * inv
            }
        }
        buf.rewind()
        buf.asFloatBuffer().put(a)
        buf.rewind()
    }
}
