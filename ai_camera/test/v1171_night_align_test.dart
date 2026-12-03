import 'dart:io';

import 'package:ai_camera/config/features_v1171.dart';
import 'package:ai_camera/services/native_camera.dart';
import 'package:ai_camera/services/night_align.dart';
import 'package:flutter_test/flutter_test.dart';

String _src(String p) => File(p).readAsStringSync();

void main() {
  test('flags on', () {
    expect(kNightTileAlign, isTrue);
    expect(kProNightSharpestFrame, isTrue);
  });

  test('align per mode', () {
    expect(nightAlignFor(pro: false), 'tile');
    expect(nightAlignFor(pro: true), 'sharpest');
    expect(nightAlignFor(pro: false, tile: false), 'global');
    expect(nightAlignFor(pro: true, sharpest: false), 'global');
    // the tile flag never changes Pro, the sharpest flag never changes Normal
    expect(nightAlignFor(pro: true, tile: false), 'sharpest');
    expect(nightAlignFor(pro: false, sharpest: false), 'tile');
  });

  test('notes', () {
    expect(
      nightNoteFor(used: 7, offered: 8, align: 'tile'),
      'Night · 7 frames merged',
    );
    expect(
      nightNoteFor(used: 7, offered: 8, align: 'tile', manual: true),
      'Night · 7 frames merged · long exposure',
    );
    expect(nightNoteFor(used: 1, offered: 1, align: 'global'), 'Night');
    expect(
      nightNoteFor(used: 1, offered: 10, align: 'sharpest'),
      'Night · sharpest of 10 frames',
    );
  });

  test('result map', () {
    final r = NightMergeResult.fromMap({
      'path': '/x.jpg',
      'used': 1,
      'offered': 9,
      'align': 'sharpest',
      'keptFrame': 4,
    });
    expect(r.align, 'sharpest');
    expect(r.keptFrame, 4);
    final old = NightMergeResult.fromMap({'path': '/x.jpg', 'used': 3});
    expect(old.align, 'global');
    expect(old.keptFrame, 0);
  });

  test('wiring: Dart → channel → native', () {
    final home = _src('lib/screens/home_camera_screen.dart');
    expect(home, contains('_nightBurst(c, plan, nightAlignFor(pro: pro))'));
    expect(home, contains('align: align,'));
    expect(
      home,
      contains("if (align == 'sharpest') return (paths.first, 'Night');"),
    );
    final nc = _src('lib/services/native_camera.dart');
    expect("'align': align,".allMatches(nc).length, 2);
    const k = 'android/app/src/main/kotlin/com/ankush/ai_camera';
    final act = _src('$k/MainActivity.kt');
    expect(act, contains('align = call.argument<String>("align") ?: "global"'));
    expect(act, contains('NightMerge.mergeJpegs(paths, out, tone, align)'));
    expect(
      _src('$k/NightCapture.kt'),
      contains('NightMerge(main.width, main.height, plan.tone, plan.align)'),
    );
    final m = _src('$k/NightMerge.kt');
    expect(m, contains('if (align == "sharpest") return keepIfSharpest()'));
    expect(m, contains('tm.add(y8, u8, v8, dx, dy, sumY, sumU, sumV)'));
    expect(m, contains('catch (e: OutOfMemoryError)'));
    expect(_src('$k/TileAlign.kt'), contains('class TileMerger'));
  });
}
