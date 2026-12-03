import 'dart:io';

// v11.71 (AB-12) — pure tests for the v11.71 switches.
import 'package:ai_camera/config/features_v1171.dart';
import 'package:ai_camera/models/quality_tier.dart';
import 'package:ai_camera/services/fal_seedvr.dart';
import 'package:ai_camera/screens/video_screen.dart';
import 'package:ai_camera/services/account_service.dart';
import 'package:ai_camera/services/saved_styles.dart';
import 'package:ai_camera/services/style_samples.dart';
import 'package:ai_camera/services/video_service.dart';
import 'package:ai_camera/widgets/style_library_sheet.dart';
import 'package:flutter/material.dart';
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
}
