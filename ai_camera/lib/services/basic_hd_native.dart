import 'dart:async';
import 'dart:io';


import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'basic_hd.dart';

/// v11.71 Basic HD (test): drives the whole on-device pipeline. Decode and
/// x4v3 + JPEG run natively (BasicHd.kt, MethodChannel ai_camera/basic_hd);
/// Auto Tone, denoise and boost run in Dart isolates (basic_hd.dart).
/// Free: no credits, no network.

class BasicHdResult {
  BasicHdResult({
    required this.outPath,
    required this.inWidth,
    required this.inHeight,
    required this.outWidth,
    required this.outHeight,
    required this.backend,
    required this.fallbacks,
    required this.tiles,
    required this.decodeMs,
    required this.toneMs,
    required this.denoiseMs,
    required this.boostMs,
    required this.x4v3Ms,
    required this.x4v3InitMs,
    required this.saveMs,
    required this.totalMs,
    required this.skippedX4v3,
  });
  final String outPath;
  final int inWidth, inHeight, outWidth, outHeight;
  final String backend;
  final List<String> fallbacks;
  final int tiles;
  final int decodeMs, toneMs, denoiseMs, boostMs, x4v3Ms, x4v3InitMs, saveMs;
  final int totalMs;
  final bool skippedX4v3;

  String get backendLabel => switch (backend) {
    'gpu' => 'GPU',
    'nnapi' => 'NNAPI',
    'cpu' => 'CPU',
    'skipped' => 'Skipped',
    _ => backend,
  };

  String summary() =>
      'BasicHD ${inWidth}x$inHeight -> ${outWidth}x$outHeight '
      'backend=$backendLabel tiles=$tiles | decode ${decodeMs}ms, '
      'auto tone ${toneMs}ms, denoise ${denoiseMs}ms, boost ${boostMs}ms, '
      'x4v3 ${x4v3Ms}ms (init ${x4v3InitMs}ms), save ${saveMs}ms, '
      'total ${totalMs}ms${fallbacks.isEmpty ? '' : ' | fallbacks: ${fallbacks.join('; ')}'}';
}

/// Progress: a step name ("Decode", "Auto tone", "Denoise", "Boost",
/// "x4v3", "Save") and, for x4v3, tiles done / total.
typedef BasicHdProgress = void Function(String step, int done, int total);

class BasicHdNative {
  static const _ch = MethodChannel('ai_camera/basic_hd');
  static BasicHdProgress? _tileCb;
  static bool _hooked = false;

  static void _hook() {
    if (_hooked) return;
    _hooked = true;
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'progress') {
        final m = Map<String, dynamic>.from(call.arguments as Map);
        _tileCb?.call('x4v3', m['done'] as int, m['total'] as int);
      }
      return null;
    });
  }

  /// [backend]: auto | gpu | nnapi | cpu.
  static Future<BasicHdResult> run(
    String srcPath, {
    bool skipX4v3 = false,
    String backend = 'auto',
    BasicHdProgress? onProgress,
  }) async {
    _hook();
    final total = Stopwatch()..start();
    final tmp = await getTemporaryDirectory();
    final dir = Directory(p.join(tmp.path, 'basic_hd'));
    await dir.create(recursive: true);
    final made = <String>[];
    try {
      onProgress?.call('Decode', 0, 0);
      final d = Map<String, dynamic>.from(
        await _ch.invokeMethod('decode', {
          'path': srcPath,
          'outDir': dir.path,
          'proxyLong': 1280,
        }) as Map,
      );
      final w = d['width'] as int, h = d['height'] as int;
      final raw = d['raw'] as String, proxyPath = d['proxy'] as String;
      made..add(raw)..add(proxyPath);
      final rgba = await File(raw).readAsBytes();
      final proxy = await File(proxyPath).readAsBytes();
      final decodeMs = total.elapsedMilliseconds;

      onProgress?.call('Auto tone · Denoise · Boost', 0, 0);
      final steps = await runBasicHdSteps(
        rgba,
        w,
        h,
        proxy: proxy,
        proxyW: d['proxyWidth'] as int,
        proxyH: d['proxyHeight'] as int,
      );
      final boosted = p.join(dir.path, 'bhd_boost_${DateTime.now().microsecondsSinceEpoch}.rgba');
      made.add(boosted);
      await File(boosted).writeAsBytes(rgba, flush: true);

      final out = p.join(
        tmp.path,
        'basichd_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      onProgress?.call(skipX4v3 ? 'Save' : 'x4v3', 0, 0);
      _tileCb = onProgress;
      final Map<String, dynamic> f;
      try {
        f = Map<String, dynamic>.from(
          await _ch.invokeMethod('finish', {
            'raw': boosted,
            'width': w,
            'height': h,
            'out': out,
            'quality': kBhdJpegQuality,
            'skipX4v3': skipX4v3,
            'backend': backend,
          }) as Map,
        );
      } finally {
        _tileCb = null;
      }
      total.stop();
      final r = BasicHdResult(
        outPath: f['out'] as String,
        inWidth: w,
        inHeight: h,
        outWidth: f['outWidth'] as int,
        outHeight: f['outHeight'] as int,
        backend: f['backend'] as String,
        fallbacks: [for (final e in (f['fallbacks'] as List? ?? const [])) '$e'],
        tiles: (f['tiles'] as int?) ?? 0,
        decodeMs: decodeMs,
        toneMs: steps.toneMs,
        denoiseMs: steps.denoiseMs,
        boostMs: steps.boostMs,
        x4v3Ms: (f['x4v3Ms'] as int?) ?? 0,
        x4v3InitMs: (f['x4v3InitMs'] as int?) ?? 0,
        saveMs: (f['saveMs'] as int?) ?? 0,
        totalMs: total.elapsedMilliseconds,
        skippedX4v3: skipX4v3,
      );
      debugPrint(r.summary());
      return r;
    } finally {
      for (final m in made) {
        try {
          File(m).deleteSync();
        } catch (_) {}
      }
    }
  }

}
