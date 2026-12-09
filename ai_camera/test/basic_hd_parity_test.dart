// v11.71 Basic HD: Dart steps 1–3 vs the box set12 Python/OpenCV reference
// on set11_1_dimroom.jpg (identical decoded input pixels). Heavy (13 MP):
// runs only with BASIC_HD_PARITY_DIR=<dir with in.rgba, proxy.rgba,
// ref_denoise.rgba, ref_out.rgba, meta.json> (tools/basic_hd/parity_ref.py).
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ai_camera/services/basic_hd.dart';
import 'package:ai_camera/services/tone.dart';
import 'package:flutter_test/flutter_test.dart';

({double mean, int max, double psnr, double over2}) _cmp(Uint8List a, Uint8List b) {
  var sum = 0, mx = 0, over = 0, n = 0;
  var se = 0.0;
  for (var i = 0; i < a.length; i++) {
    if ((i & 3) == 3) continue;
    final d = (a[i] - b[i]).abs();
    sum += d;
    se += d * d;
    if (d > mx) mx = d;
    if (d > 2) over++;
    n++;
  }
  final mse = se / n;
  return (
    mean: sum / n,
    max: mx,
    psnr: mse == 0 ? 99.0 : 10 * math.log(255 * 255 / mse) / math.ln10,
    over2: over / n,
  );
}

void main() {
  final dir = Platform.environment['BASIC_HD_PARITY_DIR'];
  test('set12 parity (steps 1–3)', () async {
    if (dir == null || dir.isEmpty) {
      markTestSkipped('BASIC_HD_PARITY_DIR not set');
      return;
    }
    final meta = jsonDecode(File('$dir/meta.json').readAsStringSync()) as Map;
    final w = meta['w'] as int, h = meta['h'] as int;
    final pw = meta['pw'] as int, ph = meta['ph'] as int;
    final input = File('$dir/in.rgba').readAsBytesSync();
    final proxy = File('$dir/proxy.rgba').readAsBytesSync();
    final tone = autoToneFor(toneStatsOf(proxy, pw, ph));
    final t = meta['tone'] as Map;
    expect(tone.exposure, closeTo(t['exposure'] as num, 1e-6));
    expect(tone.saturation, closeTo(t['saturation'] as num, 1e-6));

    final work = Uint8List.fromList(input);
    final sw = Stopwatch()..start();
    final times = await runBasicHdSteps(work, w, h, proxy: proxy, proxyW: pw, proxyH: ph);
    final total = sw.elapsedMilliseconds;
    final ref = File('$dir/ref_out.rgba').readAsBytesSync();
    final c = _cmp(work, ref);
    File('$dir/dart_out.rgba').writeAsBytesSync(work);

    // Denoise alone (tone → bilateral) for a tighter check of step 2.
    final den = Uint8List.fromList(input);
    applyToneRgbaInPlace(den, tone);
    final denOut = bilateralYccRgba(den, w, h);
    final cd = _cmp(denOut, File('$dir/ref_denoise.rgba').readAsBytesSync());

    final report = 'BASICHD_PARITY ${w}x$h box-dart times: tone=${times.toneMs}ms '
        'denoise=${times.denoiseMs}ms boost=${times.boostMs}ms total=${total}ms\n'
        'denoise vs ref: mean=${cd.mean.toStringAsFixed(4)} max=${cd.max} '
        'psnr=${cd.psnr.toStringAsFixed(2)}dB >2: ${(cd.over2 * 100).toStringAsFixed(3)}%\n'
        'steps1-3 vs ref: mean=${c.mean.toStringAsFixed(4)} max=${c.max} '
        'psnr=${c.psnr.toStringAsFixed(2)}dB >2: ${(c.over2 * 100).toStringAsFixed(3)}%';
    // ignore: avoid_print
    print(report);
    File('$dir/parity_report.txt').writeAsStringSync(report);
    expect(cd.psnr, greaterThan(45));
    expect(c.psnr, greaterThan(40));
    expect(c.mean, lessThan(1.0));
  }, timeout: const Timeout(Duration(minutes: 15)));
}
