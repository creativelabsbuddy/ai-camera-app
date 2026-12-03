// v11.71 item 11: approved boosted-colour prompt on the Flare Pro Photo
// path only (Sunburst / Night / Portrait / Macro / zoom / filters unchanged).
import 'dart:io';

import 'package:ai_camera/config/ai_config.dart';
import 'package:ai_camera/config/features_v1171.dart';
import 'package:ai_camera/models/photo_look.dart';
import 'package:ai_camera/services/enhance_service.dart';
import 'package:ai_camera/services/prompt_builder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const approved =
      'Restore this photo: remove blur, noise, pixelation and compression artifacts, '
      'and recover natural fine detail with realistic textures. '
      'Keep the exact same scene, framing, people, objects and identity; '
      'do not add, remove or redesign anything, and do not invent facial details. '
      'Boost the colours: make them richer, more vibrant and post-ready, with pleasing contrast. '
      'Where details are irrecoverable, preserve natural softness rather than inventing information. '
      'Target a very detailed Ultra HD result with crisp fine texture.';
  final f = File('x.jpg');

  test('flag on; Flare photo prompt = the approved prompt exactly', () {
    expect(kFlareColorBoost, isTrue);
    expect(buildEnhancePrompt(colorBoost: true), approved);
    final j = EnhanceJob(image: f, photoLook: PhotoLook.studio);
    expect(j.model, AiConfig.model);
    expect(j.colorBoost, isTrue);
  });

  test('Sunburst Natural, Night, Portrait, Macro keep the restore prompt', () {
    final natural = EnhanceJob(image: f, photoLook: PhotoLook.natural);
    expect(natural.model, isNot(AiConfig.model));
    expect(natural.colorBoost, isFalse);
    for (final m in ['portrait', 'macro']) {
      expect(EnhanceJob(image: f, mode: m).colorBoost, isFalse, reason: m);
    }
    expect(EnhanceJob(image: f, night: true).colorBoost, isFalse);
    expect(buildEnhancePrompt(), startsWith(kUniversalEnhancePrompt));
    expect(buildEnhancePrompt(), isNot(contains('Boost the colours')));
    expect(
      buildEnhancePrompt(colorBoost: true, portrait: true),
      startsWith(kPortraitEnhancePrompt),
    );
  });

  test('wiring: job prompt passes colorBoost', () {
    final s = File('lib/services/enhance_service.dart').readAsStringSync();
    expect(s, contains('colorBoost: colorBoost,'));
    expect(s, contains('model == AiConfig.model &&'));
  });
}
