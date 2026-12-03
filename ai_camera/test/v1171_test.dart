// v11.71 (AB-12) — pure tests for the v11.71 switches.
import 'package:ai_camera/config/features_v1171.dart';
import 'package:ai_camera/models/quality_tier.dart';
import 'package:ai_camera/services/fal_seedvr.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
