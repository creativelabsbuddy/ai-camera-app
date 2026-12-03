import 'dart:io';

// v11.71 (AB-12) — pure tests for the v11.71 switches.
import 'package:ai_camera/config/features_v1171.dart';
import 'package:ai_camera/models/quality_tier.dart';
import 'package:ai_camera/services/fal_seedvr.dart';
import 'package:ai_camera/screens/preview_screen.dart';
import 'package:ai_camera/screens/video_screen.dart';
import 'package:ai_camera/services/ai_call.dart';
import 'package:ai_camera/services/edit_v1170.dart';
import 'package:ai_camera/services/enhance_service.dart';
import 'package:ai_camera/services/look_service.dart' show customTierFor;
import 'package:ai_camera/services/tone.dart';
import 'package:image/image.dart' as img;
import 'package:ai_camera/services/account_service.dart';
import 'package:ai_camera/services/saved_styles.dart';
import 'package:ai_camera/services/style_samples.dart';
import 'package:ai_camera/services/video_service.dart';
import 'package:ai_camera/widgets/style_library_sheet.dart';
import 'package:flutter/material.dart';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _settle(WidgetTester t, [int n = 8]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  group('item 1 Ultra HD (fal SeedVR2)', () {
    test('flag default off → single HD tier unchanged', () {
      expect(kUhdTier, isFalse);
      for (final t in QualityTier.values) {
        expect(enhanceTierFor(t), QualityTier.hd);
        expect(isUhdJob(t), isFalse);
      }
      expect(QualityTier.activePicker, [QualityTier.hd]);
      expect(QualityTier.chipVisible, isFalse);
    });

    test('SeedVR2 body: factor always 2, noise 0.1, png', () {
      final b = buildSeedvrBody('data:x');
      expect(b['upscale_mode'], 'factor');
      expect(b['upscale_factor'], 2);
      expect(kUhdFactor, 2);
      expect(b['noise_scale'], 0.1);
      expect(b['output_format'], 'png');
    });

    test('label is Ultra HD / UHD, never 4K', () {
      expect(QualityTier.ultraHd.label, 'Ultra HD');
      expect(QualityTier.ultraHd.shortLabel, 'UHD');
    });
  });

  group('item 2 video off (test phase)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      AccountService.resetForTest();
      SavedStyles.resetForTest(SavedStyles());
      StyleSamples.resetForTest(StyleSamples(url: '', key: ''));
    });

    test('flag default off', () => expect(kVideoEnabled, isFalse));

    testWidgets('Custom window: AI Photo only, even from the Video entry', (
      t,
    ) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 2.6;
      addTearDown(t.view.reset);
      VideoService.resetForTest(VideoService());
      await t.pumpWidget(
        const MaterialApp(
          home: VideoScreen(custom: true, customPhotoFirst: false),
        ),
      );
      await _settle(t, 4);
      expect(find.byKey(const ValueKey('custom_segments')), findsNothing);
      expect(find.byKey(const ValueKey('custom_seg_video')), findsNothing);
      expect(find.byKey(const ValueKey('custom_photo_panel')), findsOneWidget);
      expect(find.byKey(const ValueKey('video_prompt')), findsNothing);
    });

    testWidgets('Styles sheet: no Video tab, Custom says AI Photo', (t) async {
      t.view.physicalSize = const Size(1080, 2400);
      t.view.devicePixelRatio = 2.6;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showStyleLibrarySheet(ctx, videoFirst: true),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await _settle(t, 6);
      expect(find.byKey(const ValueKey('style_library_sheet')), findsOneWidget);
      expect(find.byKey(const ValueKey('styles_tab_video')), findsNothing);
      expect(find.byKey(const ValueKey('styles_tab_photo')), findsNothing);
      expect(find.textContaining('AI Video'), findsNothing);
    });

    test('camera / preview / quick row are gated by kVideoEnabled', () {
      final home = File('lib/screens/home_camera_screen.dart').readAsStringSync();
      expect(
        RegExp(r'_startVideoStyle\(AiStyle s, \{File\? photo\}\) async \{\n\s+if \(!kVideoEnabled\) return;')
            .hasMatch(home),
        isTrue,
      );
      expect(home, contains('if (kVideoEnabled) unawaited(VideoService.instance.refreshOptions());'));
      final quick = File('lib/widgets/styles_quick_panel.dart').readAsStringSync();
      expect(quick, contains('kVideoEnabled'));
      final prev = File('lib/screens/preview_screen.dart').readAsStringSync();
      expect(prev, contains('if (!kVideoEnabled) return; // v11.71 test phase: video off'));
    });
  });

  group('item 3 no tone bar', () {
    test('flag on', () => expect(kNoToneBar, isTrue));

    testWidgets('Normal capture: no Auto Tone / Adjust / Reset / chips', (
      t,
    ) async {
      SharedPreferences.setMockInitialValues({});
      AccountService.resetForTest();
      final dir = Directory.systemTemp.createTempSync('v1171p');
      addTearDown(() => dir.deleteSync(recursive: true));
      final photo = File('${dir.path}/shot.jpg')
        ..writeAsBytesSync(
          img.encodeJpg(
            img.Image(width: 64, height: 48)..clear(img.ColorRgb8(40, 45, 70)),
          ),
        );
      final fake = _FakeEnhance();
      await t.pumpWidget(
        MaterialApp(
          home: PreviewScreen(
            imageFile: photo,
            enhanceService: fake,
            tonePreset: TonePreset.warm,
          ),
        ),
      );
      for (var i = 0; i < 10; i++) {
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await t.pump();
      }
      expect(fake.jobs, isEmpty);
      expect(find.byKey(const ValueKey('tone_bar')), findsNothing);
      expect(find.byKey(const ValueKey('tone_auto_toggle')), findsNothing);
      expect(find.byKey(const ValueKey('tone_adjust')), findsNothing);
      expect(find.byKey(const ValueKey('tone_reset')), findsNothing);
      expect(find.byKey(const ValueKey('tone_vivid')), findsNothing);
      expect(find.textContaining('Auto Tone'), findsNothing);
      await t.pump(const Duration(seconds: 2));
    });
  });

  group('item 4 under-eye / eye blur', () {
    test('kRetouchEyeFix on; growPolygon scales about the centre', () {
      expect(kRetouchEyeFix, isTrue);
      final g = growPolygon(const [Offset(0, 0), Offset(2, 0), Offset(2, 2), Offset(0, 2)], 1.5, 2);
      expect(g.first, const Offset(-0.5, -1));
      expect(g[2], const Offset(2.5, 3));
    });

    test('under-eye lifts the dark circle, never the lashes, no white patch', () {
      final (px, w, h, face) = _eyeFace();
      final before = Uint8List.fromList(px);
      renderEditPixels(px, w, h, const EditRecipe(retouch: RetouchParams(underEye: 1)), faces: [face]);
      double meanL(Uint8List p, int x0, int x1, int y0, int y1) {
        var s = 0.0;
        var c = 0;
        for (var y = y0; y < y1; y++) {
          for (var x = x0; x < x1; x++) {
            s += _l(p, (y * w + x) * 4);
            c++;
          }
        }
        return s / c;
      }
      // Lashes (rows 88–90) unchanged.
      expect((meanL(px, 66, 86, 88, 91) - meanL(before, 66, 86, 88, 91)).abs(), lessThan(3));
      // Dark circle lifted.
      final lift = meanL(px, 66, 86, 93, 100) - meanL(before, 66, 86, 93, 100);
      expect(lift, greaterThan(5));
      // Nothing in the patch brighter than the cheek (+ noise margin).
      final cheek = meanL(before, 66, 86, 106, 112);
      for (var y = 91; y < 104; y++) {
        for (var x = 60; x < 92; x++) {
          expect(_l(px, (y * w + x) * 4), lessThan(cheek + 10), reason: 'white patch at $x,$y');
        }
      }
    });

    test('smooth skin keeps the eye, lids and lashes sharp', () {
      final (px, w, h, face) = _eyeFace();
      final before = Uint8List.fromList(px);
      renderEditPixels(px, w, h, const EditRecipe(retouch: RetouchParams(smooth: 1, faceLight: 1)), faces: [face]);
      var maxD = 0;
      for (var y = 78; y < 92; y++) {
        for (var x = 62; x < 90; x++) {
          final ex = (x - 76) / 12, ey = (y - 84) / 4;
          final lash = y >= 88 && y <= 90 && x >= 64 && x <= 88;
          if (ex * ex + ey * ey > 1 && !lash) continue; // eye + lashes only
          final i = (y * w + x) * 4;
          for (var c = 0; c < 3; c++) {
            maxD = math.max(maxD, (px[i + c] - before[i + c]).abs());
          }
        }
      }
      expect(maxD, lessThan(12), reason: 'eye area nearly untouched');
    });
  });

  group('item 5 Adjust None first', () {
    test('None is first and zeros every slider', () {
      expect(kAdjustNone, isTrue);
      final row = adjustPresetRow(const [AdjustPreset('Mine', AdjustParams(contrast: 0.3))]);
      expect(row.map((p) => p.name), ['None', 'Clear', 'Bright', 'Punchy', 'Soft', 'Mine']);
      expect(row.first.params.isNeutral, isTrue);
      expect(row.first.params, const AdjustParams());
      expect(row.first.builtIn, isTrue);
    });
  });

  group('item 6 Auto Retouch toggle off by default', () {
    test('a new recipe has no retouch; toggle on/off keeps spots', () {
      expect(kAutoRetouchToggle, isTrue);
      const r = EditRecipe();
      expect(r.retouch.isAuto, isFalse);
      expect(r.retouch.faceNeutral, isTrue);
      const spots = RetouchParams(spots: [BlemishSpot(0.4, 0.4, 0.01)]);
      final on = spots.withAuto(true);
      expect(on.isAuto, isTrue);
      expect(on.spots.length, 1);
      final off = on.withAuto(false);
      expect(off.faceNeutral, isTrue);
      expect(off.isAuto, isFalse);
      expect(off.spots.length, 1);
    });

    test('editor shows a toggle (FilterChip), not a one-shot button', () {
      final src = File('lib/screens/photo_editor_screen.dart').readAsStringSync();
      expect(src, contains('selected: hasFace && rt.isAuto'));
      expect(src, contains('rt.withAuto(on)'));
    });
  });

  group('item 7 zoom chips in the top bar', () {
    test('Zoom mode + Bright spot live in the top bar row', () {
      expect(kZoomChipsInTopBar, isTrue);
      final h = File('lib/screens/home_camera_screen.dart').readAsStringSync();
      final top = h.indexOf('TopFlashButton(');
      final topEnd = h.indexOf('const LiveCreditsPill(),', top);
      final chips = h.indexOf('if (kZoomChipsInTopBar && _showZoomModeChip)');
      expect(chips, greaterThan(top));
      expect(chips, lessThan(topEnd));
      expect(h, contains('if (_showZoomModeChip && !kZoomChipsInTopBar)'));
    });
  });

  group('item 8 no custom prompt HD / Full HD chips', () {
    test('custom change is always the HD tier', () {
      expect(kNoCustomTierChips, isTrue);
      for (final t in QualityTier.values) {
        expect(customTierFor(t), QualityTier.hd);
      }
      for (final f in ['lib/widgets/custom_photo_panel.dart', 'lib/widgets/look_sheet.dart']) {
        final src = File(f).readAsStringSync();
        expect(src, contains('if (!kNoCustomTierChips)'), reason: f);
        expect(src, contains('customTierFor(widget.tier)'), reason: f);
      }
    });
  });
}

class _FakeEnhance extends EnhanceService {
  final jobs = <EnhanceJob>[];

  @override
  Future<EnhanceResult> enhance(EnhanceJob job, {AiCancelToken? cancel}) async {
    jobs.add(job);
    return const EnhanceResult();
  }
}

double _l(Uint8List px, int i) =>
    0.299 * px[i] + 0.587 * px[i + 1] + 0.114 * px[i + 2];

/// 200x200 face: skin with fine noise, a left eye (white + iris), dark
/// lashes just under it, a dark circle band, normal cheek below.
(Uint8List, int, int, FaceGeom) _eyeFace() {
  const w = 200, h = 200;
  final rnd = math.Random(7);
  final px = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = (y * w + x) * 4;
      final n = rnd.nextInt(9) - 4;
      var r = 196 + n, g = 150 + n, b = 124 + n;
      final ex = (x - 76) / 12, ey = (y - 84) / 4;
      if (ex * ex + ey * ey <= 1) {
        final iris = (x - 76).abs() < 4;
        r = iris ? 50 : 230;
        g = iris ? 40 : 228;
        b = iris ? 35 : 225;
      } else if (y >= 88 && y <= 90 && x >= 64 && x <= 88) {
        r = 40; g = 30; b = 30; // lashes
      } else if (y >= 92 && y <= 100 && x >= 64 && x <= 88) {
        r = 160 + n; g = 118 + n; b = 102 + n; // dark circle
      }
      px[i] = r.clamp(0, 255);
      px[i + 1] = g.clamp(0, 255);
      px[i + 2] = b.clamp(0, 255);
      px[i + 3] = 255;
    }
  }
  List<Offset> ellipse(double cx, double cy, double rx, double ry, int k) => [
    for (var j = 0; j < k; j++)
      Offset(cx + rx * math.cos(2 * math.pi * j / k), cy + ry * math.sin(2 * math.pi * j / k)),
  ];
  final face = FaceGeom(
    box: const Rect.fromLTWH(0.2, 0.2, 0.6, 0.6),
    oval: ellipse(0.5, 0.5, 0.3, 0.34, 24),
    leftEye: ellipse(76 / w, 84 / h, 12 / w, 4 / h, 12),
  );
  return (px, w, h, face);
}
