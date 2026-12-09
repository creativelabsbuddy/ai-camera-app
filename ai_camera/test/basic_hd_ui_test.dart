import 'package:ai_camera/config/features_v1171.dart';
import 'package:ai_camera/widgets/basic_hd_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Basic HD flag is on in this test build', () {
    expect(kBasicHdOnDevice, isTrue);
  });

  testWidgets('options sheet toggles skip x4v3 + backend', (t) async {
    BasicHdOptions? got;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: BasicHdChip(
                on: true,
                onTap: () async {
                  got = await showBasicHdOptions(ctx, const BasicHdOptions());
                },
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Basic HD'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('basic_hd_chip')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const ValueKey('basic_hd_skip')));
    await t.tap(find.text('CPU'));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('basic_hd_done')));
    await t.pumpAndSettle();
    expect(got!.on, isTrue);
    expect(got!.skipX4v3, isTrue);
    expect(got!.backend, 'cpu');
  });
}
