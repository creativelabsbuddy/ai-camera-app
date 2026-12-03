// v11.71 Normal HDR Extension: pure rules + wiring (no device here; the
// native part is compile-checked only).
import 'dart:io';

import 'package:ai_camera/config/features_v1171.dart';
import 'package:ai_camera/models/capture_mode.dart';
import 'package:ai_camera/models/shoot_mode.dart';
import 'package:ai_camera/services/hdr_extension.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('wanted only in Normal + Photo, never Pro / Night / other modes', () {
    expect(kNormalHdrExtension, isTrue);
    expect(
      normalHdrWanted(mode: CaptureMode.normal, shoot: ShootMode.photo, night: false),
      isTrue,
    );
    expect(
      normalHdrWanted(mode: CaptureMode.pro, shoot: ShootMode.photo, night: false),
      isFalse,
    );
    for (final s in ShootMode.values.where((m) => m != ShootMode.photo)) {
      expect(
        normalHdrWanted(mode: CaptureMode.normal, shoot: s, night: false),
        isFalse,
        reason: s.name,
      );
    }
    expect(
      normalHdrWanted(mode: CaptureMode.normal, shoot: ShootMode.photo, night: true),
      isFalse,
    );
    expect(
      normalHdrWanted(
        mode: CaptureMode.normal,
        shoot: ShootMode.photo,
        night: false,
        enabled: false,
      ),
      isFalse,
    );
  });

  test('re-open only when it changes something', () {
    bool r(bool w, bool a, String s, bool refused) => hdrReopenNeeded(
      want: w,
      applied: a,
      state: s,
      cameraRefused: refused,
    );
    expect(r(true, true, 'active', false), isFalse);
    expect(r(true, false, 'off', false), isTrue);
    expect(r(true, false, 'off', true), isFalse); // phone has no HDR
    expect(r(false, true, 'active', false), isTrue);
    expect(r(false, true, 'unsupported', false), isFalse);
    expect(kHdrNeverStates, containsAll(['unsupported', 'no_analysis', 'bind_failed']));
  });

  test('native fork: analysis + video guards and plain-selector fallback', () {
    const dir =
        'packages/camera_android_camerax/android/src/main/java/io/flutter/plugins/camerax/';
    final h = File('${dir}HdrExtension.java').readAsStringSync();
    expect(h, contains('isImageAnalysisSupported(base, ExtensionMode.HDR)'));
    expect(h, contains('isExtensionAvailable(base, ExtensionMode.HDR)'));
    expect(h, contains('st = "video";'));
    expect(h, contains('static volatile boolean wanted = false;'));
    final p = File('${dir}ProcessCameraProviderProxyApi.java').readAsStringSync();
    expect(p, contains('if (sel == cameraSelector) throw e;'));
    expect(p, contains('HdrExtension.onUnbindAll();'));
    final g = File('packages/camera_android_camerax/android/build.gradle.kts')
        .readAsStringSync();
    expect(g, contains('camera-extensions:\${cameraxVersion}'));
  });

  test('home wiring: decided before initialize, synced on mode changes', () {
    final s = File('lib/screens/home_camera_screen.dart').readAsStringSync();
    final set = s.indexOf('await CameraExtras.setHdr(hdrWant);');
    final init = s.indexOf('await controller.initialize();');
    expect(set, greaterThan(0));
    expect(set, lessThan(init));
    expect(s, contains('await _syncHdr(); // v11.71'));
  });
}
