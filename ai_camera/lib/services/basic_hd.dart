import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'tone.dart';

/// v11.71 "Basic HD (test)" — free on-device pipeline (no server, no AI
/// call, no credits). Mirrors the box test set12
/// (ondevice_test/run_set12_denoise_boost_x4v3.py):
///  1. Auto Tone (tone.dart): stats on a ≤1280 px proxy, applied at native
///     resolution.
///  2. Denoise: bilateral filter in YCrCb (OpenCV-style), d=7,
///     sigmaSpace 7, sigmaColor 8 on luma and 55 on both chroma channels.
///  3. Boost: vibrance 0.20, clarity USM (sigma 0.012 × long side, amount
///     0.18, threshold 3), fine USM (sigma 1.0, amount 0.45, threshold 4).
///  4. realesr-general-x4v3 2x — native side (BasicHd.kt, TFLite).
/// The native photo pixels are never downscaled. Pure maths here (RGBA
/// bytes, unit tested); [runBasicHdSteps] splits the image into row bands
/// processed in parallel isolates.

const int kBhdBilatD = 7;
const double kBhdSigmaY = 8;
const double kBhdSigmaC = 55;
const double kBhdSigmaSpace = 7;
const double kBhdVibrance = 0.20;
const double kBhdClaritySigmaFrac = 0.012;
const double kBhdClarityAmount = 0.18;
const int kBhdClarityThreshold = 3;
const double kBhdFineSigma = 1.0;
const double kBhdFineAmount = 0.45;
const int kBhdFineThreshold = 4;
const int kBhdJpegQuality = 95;

/// Dart `num.round()` for non-negative values (the Python port uses the same).
int _r(double x) => x >= 0 ? (x + 0.5).floor() : (x - 0.5).ceil();

int _reflect101(int i, int n) {
  if (n == 1) return 0;
  while (i < 0 || i >= n) {
    if (i < 0) i = -i;
    if (i >= n) i = 2 * n - 2 - i;
  }
  return i;
}

int _clampI(int i, int n) => i < 0 ? 0 : (i >= n ? n - 1 : i);

// ---------------------------------------------------------------------------
// 2. Bilateral denoise in YCrCb (OpenCV 8U maths)
// ---------------------------------------------------------------------------

/// The 29 (dy, dx) taps of OpenCV's d=7 bilateral (radius 3, round mask).
List<(int, int)> bilateralTaps(int d) {
  final r = d ~/ 2;
  final out = <(int, int)>[];
  for (var i = -r; i <= r; i++) {
    for (var j = -r; j <= r; j++) {
      if (math.sqrt(i * i + j * j) > r) continue;
      out.add((i, j));
    }
  }
  return out;
}

/// Bilateral + YCrCb round trip on an RGBA window of [rows] × [width].
/// Output: RGBA rows [keep0, keep1) of the window. Rows outside the window
/// reflect (OpenCV BORDER_REFLECT_101) — correct at the real image edges;
/// band callers give enough halo rows so inner band edges are never used.
Uint8List bilateralYccRgba(
  Uint8List rgba,
  int width,
  int rows, {
  int keep0 = 0,
  int? keep1,
  int d = kBhdBilatD,
  double sigmaY = kBhdSigmaY,
  double sigmaC = kBhdSigmaC,
  double sigmaSpace = kBhdSigmaSpace,
}) {
  final k1 = keep1 ?? rows;
  final n = width * rows;
  final y = Uint8List(n), cr = Uint8List(n), cb = Uint8List(n);
  // OpenCV RGB2YCrCb_i (yuv_shift 14).
  for (var p = 0, i = 0; p < n; p++, i += 4) {
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
    final yy = (r * 4899 + g * 9617 + b * 1868 + 8192) >> 14;
    var c1 = ((r - yy) * 11682 + (128 << 14) + 8192) >> 14;
    var c2 = ((b - yy) * 9241 + (128 << 14) + 8192) >> 14;
    c1 = c1 < 0 ? 0 : (c1 > 255 ? 255 : c1);
    c2 = c2 < 0 ? 0 : (c2 > 255 ? 255 : c2);
    y[p] = yy > 255 ? 255 : yy;
    cr[p] = c1;
    cb[p] = c2;
  }
  final taps = bilateralTaps(d);
  final nt = taps.length;
  final dys = Int32List(nt), dxs = Int32List(nt);
  final lutY = Float64List(nt * 256), lutC = Float64List(nt * 256);
  final cy = -0.5 / (sigmaY * sigmaY), cc = -0.5 / (sigmaC * sigmaC);
  final cs = -0.5 / (sigmaSpace * sigmaSpace);
  for (var k = 0; k < nt; k++) {
    final (dy, dx) = taps[k];
    dys[k] = dy;
    dxs[k] = dx;
    final sw = math.exp((dy * dy + dx * dx) * cs);
    for (var v = 0; v < 256; v++) {
      lutY[k * 256 + v] = sw * math.exp(v * v * cy);
      lutC[k * 256 + v] = sw * math.exp(v * v * cc);
    }
  }
  final r = d ~/ 2;
  final outRows = k1 - keep0;
  final out = Uint8List(outRows * width * 4);
  final rowBase = Int32List(nt);
  for (var yy = keep0; yy < k1; yy++) {
    for (var k = 0; k < nt; k++) {
      rowBase[k] = _reflect101(yy + dys[k], rows) * width;
    }
    var o = (yy - keep0) * width * 4;
    final cRow = yy * width;
    for (var x = 0; x < width; x++) {
      final inner = x >= r && x < width - r;
      final c = cRow + x;
      final vy0 = y[c], vr0 = cr[c], vb0 = cb[c];
      var sY = 0.0, wY = 0.0, sR = 0.0, wR = 0.0, sB = 0.0, wB = 0.0;
      for (var k = 0; k < nt; k++) {
        final q =
            rowBase[k] + (inner ? x + dxs[k] : _reflect101(x + dxs[k], width));
        final kb = k << 8;
        final a = y[q];
        var dd = a - vy0;
        var w = lutY[kb + (dd < 0 ? -dd : dd)];
        sY += w * a;
        wY += w;
        final b2 = cr[q];
        dd = b2 - vr0;
        w = lutC[kb + (dd < 0 ? -dd : dd)];
        sR += w * b2;
        wR += w;
        final c3 = cb[q];
        dd = c3 - vb0;
        w = lutC[kb + (dd < 0 ? -dd : dd)];
        sB += w * c3;
        wB += w;
      }
      final yv = _r(sY / wY), crv = _r(sR / wR) - 128, cbv = _r(sB / wB) - 128;
      // OpenCV YCrCb2RGB_i.
      var rr = yv + ((crv * 22987 + 8192) >> 14);
      var gg = yv + ((cbv * -5636 + crv * -11698 + 8192) >> 14);
      var bb = yv + ((cbv * 29049 + 8192) >> 14);
      out[o] = rr < 0 ? 0 : (rr > 255 ? 255 : rr);
      out[o + 1] = gg < 0 ? 0 : (gg > 255 ? 255 : gg);
      out[o + 2] = bb < 0 ? 0 : (bb > 255 ? 255 : bb);
      out[o + 3] = 255;
      o += 4;
    }
  }
  return out;
}

// ---------------------------------------------------------------------------
// 3. Boost: vibrance + clarity USM + fine USM
// ---------------------------------------------------------------------------

/// set8 vibrance (integer, same as the Python port): sat=(max-min)·256/max,
/// boost×256 = 256 + round(a·256)·(256−sat)/256 around tone.dart luma.
void vibranceRgbaInPlace(Uint8List rgba, double amount) {
  final a = _r(amount * 256);
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    final r = rgba[i], g = rgba[i + 1], b = rgba[i + 2];
    final mx = r > g ? (r > b ? r : b) : (g > b ? g : b);
    final mn = r < g ? (r < b ? r : b) : (g < b ? g : b);
    final sat = mx > 0 ? ((mx - mn) * 256) ~/ mx : 0;
    final boost = 256 + ((a * (256 - sat)) >> 8);
    final l = (r * 54 + g * 183 + b * 19) >> 8;
    var nr = l + (((r - l) * boost) >> 8);
    var ng = l + (((g - l) * boost) >> 8);
    var nb = l + (((b - l) * boost) >> 8);
    rgba[i] = nr < 0 ? 0 : (nr > 255 ? 255 : nr);
    rgba[i + 1] = ng < 0 ? 0 : (ng > 255 ? 255 : ng);
    rgba[i + 2] = nb < 0 ? 0 : (nb > 255 ? 255 : nb);
  }
}

/// Box sizes whose 3-pass box blur ≈ a Gaussian of [sigma] (Kovesi).
List<int> boxesForGauss(double sigma, [int n = 3]) {
  final wIdeal = math.sqrt(12 * sigma * sigma / n + 1);
  var wl = wIdeal.floor();
  if (wl.isEven) wl--;
  final wu = wl + 2;
  final m = _r(
    (12 * sigma * sigma - n * wl * wl - 4 * n * wl - 3 * n) / (-4 * wl - 4),
  );
  return [for (var i = 0; i < n; i++) i < m ? wl : wu];
}

/// One channel plane blurred by a separable box of odd width [bw]
/// (BORDER_REPLICATE), rounded to 0..255 — in place via [tmp].
void _boxH(Uint8List src, Uint8List dst, int w, int h, int bw) {
  final r = bw >> 1;
  for (var y = 0; y < h; y++) {
    final row = y * w;
    var sum = 0;
    for (var k = -r; k <= r; k++) {
      sum += src[row + _clampI(k, w)];
    }
    for (var x = 0; x < w; x++) {
      dst[row + x] = (sum + (bw >> 1)) ~/ bw;
      sum += src[row + _clampI(x + r + 1, w)] - src[row + _clampI(x - r, w)];
    }
  }
}

void _boxV(Uint8List src, Uint8List dst, int w, int h, int bw) {
  final r = bw >> 1;
  final sums = Int32List(w);
  for (var x = 0; x < w; x++) {
    var s = 0;
    for (var k = -r; k <= r; k++) {
      s += src[_clampI(k, h) * w + x];
    }
    sums[x] = s;
  }
  for (var y = 0; y < h; y++) {
    final addRow = _clampI(y + r + 1, h) * w, subRow = _clampI(y - r, h) * w;
    final row = y * w;
    for (var x = 0; x < w; x++) {
      final s = sums[x];
      dst[row + x] = (s + (bw >> 1)) ~/ bw;
      sums[x] = s + src[addRow + x] - src[subRow + x];
    }
  }
}

/// ≈ cv2.GaussianBlur(σ) for a large σ: 3 box passes each way.
Uint8List _gaussLarge(Uint8List plane, int w, int h, double sigma) {
  var a = Uint8List.fromList(plane);
  var b = Uint8List(plane.length);
  for (final bw in boxesForGauss(sigma)) {
    _boxH(a, b, w, h, bw);
    _boxV(b, a, w, h, bw);
  }
  return a;
}

/// cv2.GaussianBlur(ksize = max(3, round(6σ)|1), σ), BORDER_REPLICATE.
Uint8List _gaussSmall(Uint8List plane, int w, int h, double sigma) {
  var ks = _r(sigma * 6) | 1;
  if (ks < 3) ks = 3;
  final r = ks >> 1;
  final ker = Float64List(ks);
  var s = 0.0;
  for (var i = 0; i < ks; i++) {
    final x = (i - r).toDouble();
    ker[i] = math.exp(-x * x / (2 * sigma * sigma));
    s += ker[i];
  }
  for (var i = 0; i < ks; i++) {
    ker[i] /= s;
  }
  final tmp = Float32List(plane.length);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      var acc = 0.0;
      if (x >= r && x < w - r) {
        for (var k = 0; k < ks; k++) {
          acc += ker[k] * plane[row + x + k - r];
        }
      } else {
        for (var k = 0; k < ks; k++) {
          acc += ker[k] * plane[row + _clampI(x + k - r, w)];
        }
      }
      tmp[row + x] = acc;
    }
  }
  final out = Uint8List(plane.length);
  for (var y = 0; y < h; y++) {
    final row = y * w;
    for (var x = 0; x < w; x++) {
      var acc = 0.0;
      for (var k = 0; k < ks; k++) {
        acc += ker[k] * tmp[_clampI(y + k - r, h) * w + x];
      }
      final v = _r(acc);
      out[row + x] = v > 255 ? 255 : v;
    }
  }
  return out;
}

/// Per-channel unsharp mask with a threshold (set8): diff = src − blur;
/// |diff| < thr → 0; out = src + (round(a·256)·diff) >> 8.
void unsharpRgbaInPlace(
  Uint8List rgba,
  int w,
  int h, {
  required double sigma,
  required double amount,
  required int threshold,
}) {
  final n = w * h;
  final a = _r(amount * 256);
  final plane = Uint8List(n);
  for (var c = 0; c < 3; c++) {
    for (var p = 0; p < n; p++) {
      plane[p] = rgba[p * 4 + c];
    }
    final blur = sigma >= 4
        ? _gaussLarge(plane, w, h, sigma)
        : _gaussSmall(plane, w, h, sigma);
    for (var p = 0; p < n; p++) {
      final s = plane[p];
      var d = s - blur[p];
      if ((d < 0 ? -d : d) < threshold) d = 0;
      final v = s + ((a * d) >> 8);
      rgba[p * 4 + c] = v < 0 ? 0 : (v > 255 ? 255 : v);
    }
  }
}

/// Halo rows a boost band needs (clarity 3 boxes + fine kernel).
int boostHalo(double claritySigma) {
  final boxes = boxesForGauss(claritySigma);
  var h = 0;
  for (final b in boxes) {
    h += b >> 1;
  }
  return h + 4;
}

/// Boost of an RGBA window; returns rows [keep0, keep1) (RGBA).
Uint8List boostRgba(
  Uint8List rgba,
  int w,
  int rows, {
  required double claritySigma,
  int keep0 = 0,
  int? keep1,
}) {
  vibranceRgbaInPlace(rgba, kBhdVibrance);
  unsharpRgbaInPlace(
    rgba,
    w,
    rows,
    sigma: claritySigma,
    amount: kBhdClarityAmount,
    threshold: kBhdClarityThreshold,
  );
  unsharpRgbaInPlace(
    rgba,
    w,
    rows,
    sigma: kBhdFineSigma,
    amount: kBhdFineAmount,
    threshold: kBhdFineThreshold,
  );
  final k1 = keep1 ?? rows;
  if (keep0 == 0 && k1 == rows) return rgba;
  return Uint8List.sublistView(rgba, keep0 * w * 4, k1 * w * 4);
}

// ---------------------------------------------------------------------------
// Orchestration (parallel row bands)
// ---------------------------------------------------------------------------

class BasicHdStepTimes {
  BasicHdStepTimes(this.toneMs, this.denoiseMs, this.boostMs, this.tone);
  final int toneMs;
  final int denoiseMs;
  final int boostMs;
  final ToneParams tone;
}

typedef _BandFn =
    Uint8List Function(
      Uint8List window,
      int w,
      int rows,
      int keep0,
      int keep1,
      List<double> args,
    );

Uint8List _bilatBand(
  Uint8List win,
  int w,
  int rows,
  int k0,
  int k1,
  List<double> a,
) => bilateralYccRgba(win, w, rows, keep0: k0, keep1: k1);

Uint8List _boostBand(
  Uint8List win,
  int w,
  int rows,
  int k0,
  int k1,
  List<double> a,
) => Uint8List.fromList(
  boostRgba(win, w, rows, claritySigma: a[0], keep0: k0, keep1: k1),
);

Uint8List _toneBand(
  Uint8List win,
  int w,
  int rows,
  int k0,
  int k1,
  List<double> a,
) {
  applyToneRgbaInPlace(
    win,
    ToneParams(
      exposure: a[0],
      contrast: a[1],
      highlights: a[2],
      shadows: a[3],
      warmth: a[4],
      saturation: a[5],
    ),
  );
  return win;
}

/// Runs [fn] over [bands] row bands with [halo] rows of context each side,
/// in parallel isolates; writes the result back into [rgba].
Future<void> _parallelBands(
  Uint8List rgba,
  int w,
  int h,
  int halo,
  _BandFn fn,
  List<double> args,
  int bands,
) async {
  bands = bands.clamp(1, math.max(1, h ~/ 64));
  final per = (h + bands - 1) ~/ bands;
  final jobs = <Future<(int, TransferableTypedData)>>[];
  for (var b = 0; b < bands; b++) {
    final y0 = b * per;
    final y1 = math.min(h, y0 + per);
    if (y0 >= y1) break;
    final wy0 = math.max(0, y0 - halo);
    final wy1 = math.min(h, y1 + halo);
    final win = TransferableTypedData.fromList([
      Uint8List.sublistView(rgba, wy0 * w * 4, wy1 * w * 4),
    ]);
    final k0 = y0 - wy0, k1 = y1 - wy0, rows = wy1 - wy0;
    jobs.add(
      Isolate.run(() {
        final data = win.materialize().asUint8List();
        final out = fn(data, w, rows, k0, k1, args);
        return (y0, TransferableTypedData.fromList([out]));
      }),
    );
  }
  for (final (y0, t) in await Future.wait(jobs)) {
    final out = t.materialize().asUint8List();
    rgba.setRange(y0 * w * 4, y0 * w * 4 + out.length, out);
  }
}

/// Steps 1–3 in place on native-resolution RGBA. [proxy] = the ≤1280 px
/// RGBA proxy used only for the Auto Tone stats.
Future<BasicHdStepTimes> runBasicHdSteps(
  Uint8List rgba,
  int w,
  int h, {
  required Uint8List proxy,
  required int proxyW,
  required int proxyH,
  int? workers,
}) async {
  final n = workers ?? math.min(6, math.max(1, Platform.numberOfProcessors));
  final sw = Stopwatch()..start();
  final tone = autoToneFor(toneStatsOf(proxy, proxyW, proxyH));
  await _parallelBands(rgba, w, h, 0, _toneBand, [
    tone.exposure,
    tone.contrast,
    tone.highlights,
    tone.shadows,
    tone.warmth,
    tone.saturation,
  ], n);
  final toneMs = sw.elapsedMilliseconds;
  sw.reset();
  await _parallelBands(
    rgba,
    w,
    h,
    kBhdBilatD ~/ 2 + 1,
    _bilatBand,
    const [],
    n,
  );
  final denoiseMs = sw.elapsedMilliseconds;
  sw.reset();
  final cs = kBhdClaritySigmaFrac * math.max(w, h);
  await _parallelBands(rgba, w, h, boostHalo(cs), _boostBand, [cs], n);
  final boostMs = sw.elapsedMilliseconds;
  return BasicHdStepTimes(toneMs, denoiseMs, boostMs, tone);
}
