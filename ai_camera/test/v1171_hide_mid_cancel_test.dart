import 'dart:async';
import 'dart:io';

import 'package:ai_camera/config/features_v1171.dart';
import 'package:ai_camera/models/capture_mode.dart';
import 'package:ai_camera/screens/preview_screen.dart';
import 'package:ai_camera/services/account_service.dart';
import 'package:ai_camera/services/ai_call.dart';
import 'package:ai_camera/services/ai_gate.dart';
import 'package:ai_camera/services/enhance_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _png = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
];

class _Hang extends EnhanceService {
  final started = Completer<void>();
  @override
  Future<EnhanceResult> enhance(EnhanceJob job, {AiCancelToken? cancel}) {
    started.complete();
    return Completer<EnhanceResult>().future;
  }
}

String _src(String p) => File(p).readAsStringSync();

void main() {
  late Directory dir;
  late File photo;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AccountService.resetForTest();
    AiGate.enabled = true;
    AiGate.duration = const Duration(milliseconds: 200);
    dir = Directory.systemTemp.createTempSync('hide_mid_cancel');
    photo = File('${dir.path}/shot.png')..writeAsBytesSync(_png);
  });
  tearDown(() {
    AiGate.enabled = false;
    AiGate.duration = const Duration(seconds: kAiGateSeconds);
    dir.deleteSync(recursive: true);
  });

  test('flag on; 3 s gate unchanged; Styles keep Cancel', () {
    expect(kHideMidProcessCancel, isTrue);
    expect(kAiGateSeconds, 3);
    final preview = _src('lib/screens/preview_screen.dart');
    expect(
      'kHideMidProcessCancel || _overlayLight'.allMatches(preview).length,
      2,
    );
    expect(preview, contains('_cancelAi'));
    expect(preview, contains('_confirmBeforeAi'));
    expect(preview, contains('AiGateOverlay'));
    // look_screen must still offer mid-process Cancel (Ankush: leave it)
    expect(
      _src('lib/screens/look_screen.dart'),
      contains('onCancel: _cancelRun,'),
    );
    expect(
      _src('lib/config/features_v1171.dart'),
      contains('const bool kHideMidProcessCancel = true;'),
    );
  });

  testWidgets('after the gate, processing has no Cancel button', (t) async {
    final f = _Hang();
    await t.pumpWidget(
      MaterialApp(
        home: PreviewScreen(
          imageFile: photo,
          captureZoom: 1,
          mode: CaptureMode.pro,
          enhanceService: f,
        ),
      ),
    );
    await t.pump();
    await t.pump();
    expect(find.byKey(const ValueKey('ai_gate')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai_gate_cancel')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai_cancel')), findsNothing);
    await t.pump(const Duration(milliseconds: 250));
    await t.pump();
    expect(f.started.isCompleted, isTrue);
    expect(find.byKey(const ValueKey('ai_gate')), findsNothing);
    expect(find.byKey(const ValueKey('ai_cancel')), findsNothing);
    expect(find.text('Cancel'), findsNothing);
  });

  testWidgets('Cancel in the 3 s window still works (no AI)', (t) async {
    final f = _Hang();
    await t.pumpWidget(
      MaterialApp(
        home: PreviewScreen(
          imageFile: photo,
          captureZoom: 1,
          mode: CaptureMode.pro,
          enhanceService: f,
        ),
      ),
    );
    await t.pump();
    await t.pump();
    await t.tap(find.byKey(const ValueKey('ai_gate_cancel')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(f.started.isCompleted, isFalse);
    expect(find.textContaining('Cancelled, saved original'), findsOneWidget);
    expect(find.byKey(const ValueKey('ai_cancel')), findsNothing);
  });
}
