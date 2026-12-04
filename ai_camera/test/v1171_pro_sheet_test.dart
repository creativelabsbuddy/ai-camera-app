// v11.71 Pro / credits sheet redesign ([kProSheetV2]).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:ai_camera/config/features_v1171.dart';
import 'package:ai_camera/models/products.dart';
import 'package:ai_camera/services/account_service.dart';
import 'package:ai_camera/services/entitlements.dart';
import 'package:ai_camera/services/local_ledger.dart';
import 'package:ai_camera/theme/app_theme.dart';
import 'package:ai_camera/widgets/pro_sheet_v2.dart';
import 'package:ai_camera/widgets/pro_upgrade_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _t0 = DateTime.utc(2026, 12, 5, 10);

Widget _host(Widget child) => MaterialApp(
  theme: buildAppTheme(),
  home: Scaffold(
    body: SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: child,
    ),
  ),
);

ProSheetV2 _sheet(
  CreditState? s, {
  List<Product>? bought,
  bool test = true,
  String? reason,
}) => ProSheetV2(
  state: s,
  now: _t0,
  testMode: test,
  reason: reason,
  onBuy: (p) => bought?.add(p),
);

/// flutter_test draws text with the 1em-wide Ahem font, which overflows any
/// real layout. Load the real Roboto (when the box has it) so these tests
/// measure like a phone.
Future<void> _loadRoboto() async {
  const f =
      '/usr/share/fonts/truetype/sand-box/google/Roboto/Roboto-VariableFont_wdth,wght.ttf';
  if (!File(f).existsSync()) return;
  final loader = FontLoader('Roboto')
    ..addFont(Future.value(ByteData.view(File(f).readAsBytesSync().buffer)));
  await loader.load();
  final root = Platform.environment['FLUTTER_ROOT'] ?? '/home/box/devtools/flutter';
  final icons = File('$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) {
    final il = FontLoader('MaterialIcons')
      ..addFont(Future.value(ByteData.view(icons.readAsBytesSync().buffer)));
    await il.load();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(_loadRoboto);

  test('flag: V2 on by default', () => expect(kProSheetV2, isTrue));

  group('ProSheetV2 body', () {
    testWidgets('free new account: balance, chips, plans, top-up, table', (
      t,
    ) async {
      t.view.physicalSize = const Size(1170, 3600);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(_host(_sheet(CreditState.initial(_t0))));
      expect(find.text('Credits'), findsOneWidget);
      // 2 free daily + 3 signup = 5 on the balance pill.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('sheet_balance')),
          matching: find.text('5'),
        ),
        findsOneWidget,
      );
      final chips = find.byKey(const ValueKey('balance_chips'));
      expect(find.descendant(of: chips, matching: find.text('Free today')), findsOneWidget);
      expect(find.descendant(of: chips, matching: find.text('Top-up & bonus')), findsOneWidget);
      expect(find.descendant(of: chips, matching: find.text('Plan')), findsNothing); // not Pro
      // Plan cards.
      expect(find.text('₹99'), findsOneWidget);
      expect(find.text('₹199'), findsOneWidget);
      expect(find.text('30 credits'), findsOneWidget);
      expect(find.text('60 credits'), findsOneWidget);
      expect(find.text('every month'), findsNWidgets(2));
      expect(find.text('Most credits'), findsOneWidget);
      expect(find.text('Get Pro'), findsOneWidget);
      expect(find.text('Get Pro Plus'), findsOneWidget);
      // Top-up card.
      expect(find.text('12 credits'), findsOneWidget);
      expect(find.text('₹49'), findsOneWidget);
      // Removed products are gone.
      expect(find.byKey(const ValueKey('buy_pack_25')), findsNothing);
      expect(find.byKey(const ValueKey('buy_shot_1')), findsNothing);
      expect(find.textContaining('₹5 '), findsNothing);
      expect(find.textContaining('4K'), findsNothing);
      expect(find.textContaining('faster'), findsNothing); // no unbacked claim
      // Cost table.
      final table = find.byKey(const ValueKey('cost_table'));
      for (final l in ['HD photo', 'Library style', 'Custom prompt', 'Full HD', 'Ultra HD']) {
        expect(find.descendant(of: table, matching: find.text(l)), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('test_banner')), findsOneWidget);
      expect(find.textContaining('3 credits once at signup'), findsOneWidget);
    });

    testWidgets('Pro user: title, PRO tag, Plan chip, until date, Renew', (t) async {
      t.view.physicalSize = const Size(1170, 3600);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final s = CreditState.initial(_t0).copyWith(
        subCredits: 30,
        proUntil: _t0.add(const Duration(days: 21)),
      );
      await t.pumpWidget(_host(_sheet(s)));
      expect(find.text('You are Pro'), findsOneWidget);
      expect(find.text('PRO'), findsOneWidget);
      final chips = find.byKey(const ValueKey('balance_chips'));
      expect(find.descendant(of: chips, matching: find.text('Plan')), findsOneWidget);
      expect(find.textContaining('Active until 26 Dec 2026'), findsOneWidget);
      expect(find.text('Renew'), findsNWidgets(2)); // extends the 30-day period
    });

    testWidgets('buy taps give the right products; no banner outside test mode', (
      t,
    ) async {
      t.view.physicalSize = const Size(1170, 3600);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final bought = <Product>[];
      await t.pumpWidget(
        _host(_sheet(CreditState.initial(_t0), bought: bought, test: false)),
      );
      expect(find.byKey(const ValueKey('test_banner')), findsNothing);
      await t.tap(find.byKey(const ValueKey('buy_pro_monthly')));
      await t.tap(find.byKey(const ValueKey('buy_pro_plus_monthly')));
      await t.tap(find.byKey(const ValueKey('buy_pack_12')));
      expect(bought.map((p) => p.id), ['pro_monthly', 'pro_plus_monthly', 'pack_12']);
    });

    testWidgets('loading state and reason line', (t) async {
      t.view.physicalSize = const Size(1170, 3600);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(_host(_sheet(null, reason: 'Pro needed')));
      expect(find.text('Loading balance…'), findsOneWidget);
      expect(find.text('Pro needed'), findsOneWidget);
    });

    testWidgets('narrow phone (320 dp) has no overflow', (t) async {
      t.view.physicalSize = const Size(960, 3600);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(_host(_sheet(CreditState.initial(_t0))));
      expect(t.takeException(), isNull);
    });
  });

  group('showProUpgradeSheet', () {
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      AccountService.resetForTest(ledger: LocalLedger(clock: () => _t0));
      await AccountService.instance.refresh();
    });

    Future<void> open(WidgetTester t, {bool? v2}) async {
      t.view.physicalSize = const Size(1170, 3600);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: buildAppTheme(),
          home: Scaffold(
            body: Builder(
              builder: (c) => TextButton(
                onPressed: () => showProUpgradeSheet(c, v2: v2),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
    }

    testWidgets('V2 sheet: TEST buy of the ₹49 top-up adds 12 credits', (t) async {
      await open(t);
      expect(find.byKey(const ValueKey('cost_table')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('buy_pack_12')));
      await t.pumpAndSettle();
      expect(find.text('TEST MODE purchase'), findsOneWidget);
      await t.tap(find.text('Test buy'));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      final s = AccountService.instance.state.value!;
      expect(s.packCredits, 3 + 12);
      expect(find.textContaining('TEST purchase done: 12 credits'), findsOneWidget);
    });

    testWidgets('V2 sheet: Pro Plus gives 60 plan credits', (t) async {
      await open(t);
      await t.tap(find.byKey(const ValueKey('buy_pro_plus_monthly')));
      await t.pumpAndSettle();
      await t.tap(find.text('Test buy'));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pumpAndSettle();
      final s = AccountService.instance.state.value!;
      expect([s.subCredits, s.isPro(_t0)], [60, true]);
      expect(find.text('You are Pro'), findsOneWidget);
    });

    testWidgets('flag off (v2: false) → the old sheet layout, new values', (t) async {
      await open(t, v2: false);
      expect(find.byKey(const ValueKey('cost_table')), findsNothing);
      expect(find.text('Top-up (never expires)'), findsOneWidget);
      expect(find.byKey(const ValueKey('buy_pro_monthly')), findsOneWidget);
      expect(find.byKey(const ValueKey('buy_pro_plus_monthly')), findsOneWidget);
      expect(find.byKey(const ValueKey('buy_pack_12')), findsOneWidget);
      expect(find.textContaining('100 credits'), findsNothing);
      expect(find.textContaining('4K'), findsNothing);
      expect(find.textContaining('Ultra HD 3'), findsOneWidget);
    });
  });

  // Not a check: `PRO_SHEET_PNG=/path/out.png flutter test <this file>`
  // writes a screenshot of the new sheet (real Roboto when available).
  testWidgets('render screenshot (only with PRO_SHEET_PNG)', (t) async {
    final out = Platform.environment['PRO_SHEET_PNG'];
    if (out == null || out.isEmpty) return;
    final pro = Platform.environment['PRO_SHEET_STATE'] == 'pro';
    t.view.physicalSize = const Size(1170, 4000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final key = GlobalKey();
    final s = CreditState.initial(_t0).copyWith(
      freeDaily: 2,
      packCredits: 3,
      subCredits: pro ? 30 : 0,
      proUntil: pro ? _t0.add(const Duration(days: 21)) : null,
    );
    await t.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Align(
            alignment: Alignment.topCenter,
            child: RepaintBoundary(
              key: key,
              child: Container(
                width: 390,
                decoration: const BoxDecoration(
                  color: AppColors.surfaceElevated,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
                ),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    _sheet(s),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await t.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await t.pump();
    await t.runAsync(() async {
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await b.toImage(pixelRatio: 3);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      File(out)
        ..createSync(recursive: true)
        ..writeAsBytesSync(Uint8List.view(data!.buffer));
    });
  });
}
