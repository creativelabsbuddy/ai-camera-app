import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ai_camera/services/basic_hd.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _noise(int w, int h, int seed) {
  final r = math.Random(seed);
  final out = Uint8List(w * h * 4);
  for (var i = 0; i < out.length; i++) {
    out[i] = (i & 3) == 3 ? 255 : r.nextInt(256);
  }
  return out;
}

void main() {
  test('bilateral d=7 has the 29 OpenCV taps', () {
    expect(bilateralTaps(7).length, 29);
  });

  test('boxesForGauss gives 3 odd boxes (σ 50.5 → 101×3)', () {
    expect(boxesForGauss(50.5), [101, 101, 101]);
    for (final b in boxesForGauss(12.3)) {
      expect(b.isOdd, isTrue);
    }
  });

  test('flat image is unchanged by bilateral, vibrance-neutral on grey', () {
    final w = 16, h = 12;
    final flat = Uint8List(w * h * 4);
    for (var i = 0; i < flat.length; i += 4) {
      flat[i] = 120;
      flat[i + 1] = 120;
      flat[i + 2] = 120;
      flat[i + 3] = 255;
    }
    expect(bilateralYccRgba(flat, w, h), flat);
    final v = Uint8List.fromList(flat);
    vibranceRgbaInPlace(v, 0.2);
    expect(v, flat);
  });

  test('vibrance raises saturation of a muted colour', () {
    final px = Uint8List.fromList([150, 120, 110, 255]);
    vibranceRgbaInPlace(px, 0.2);
    expect(px[0] - px[2], greaterThan(40));
  });

  test('USM sharpens an edge and leaves flat regions alone', () {
    final w = 32, h = 8;
    final img = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        final v = x < 16 ? 80 : 160;
        img[i] = v;
        img[i + 1] = v;
        img[i + 2] = v;
        img[i + 3] = 255;
      }
    }
    unsharpRgbaInPlace(img, w, h, sigma: 1.0, amount: 0.45, threshold: 4);
    expect(img[(4 * w + 15) * 4], lessThan(80));
    expect(img[(4 * w + 16) * 4], greaterThan(160));
    expect(img[(4 * w + 2) * 4], 80);
  });

  test('band processing equals single pass (bilateral + boost)', () async {
    final w = 48, h = 300;
    final src = _noise(w, h, 7);
    final single = bilateralYccRgba(Uint8List.fromList(src), w, h);
    final halo = 4;
    final banded = Uint8List(src.length);
    for (var y0 = 0; y0 < h; y0 += 70) {
      final y1 = math.min(h, y0 + 70);
      final wy0 = math.max(0, y0 - halo), wy1 = math.min(h, y1 + halo);
      final win = Uint8List.fromList(
        Uint8List.sublistView(src, wy0 * w * 4, wy1 * w * 4),
      );
      final out = bilateralYccRgba(win, w, wy1 - wy0, keep0: y0 - wy0, keep1: y1 - wy0);
      banded.setRange(y0 * w * 4, y1 * w * 4, out);
    }
    expect(banded, single);

    const cs = 6.0;
    final bs = boostRgba(Uint8List.fromList(src), w, h, claritySigma: cs);
    final bh = boostHalo(cs);
    final bb = Uint8List(src.length);
    for (var y0 = 0; y0 < h; y0 += 100) {
      final y1 = math.min(h, y0 + 100);
      final wy0 = math.max(0, y0 - bh), wy1 = math.min(h, y1 + bh);
      final win = Uint8List.fromList(
        Uint8List.sublistView(src, wy0 * w * 4, wy1 * w * 4),
      );
      final out = boostRgba(win, w, wy1 - wy0, claritySigma: cs, keep0: y0 - wy0, keep1: y1 - wy0);
      bb.setRange(y0 * w * 4, y1 * w * 4, out);
    }
    expect(bb, bs);
  });
}
