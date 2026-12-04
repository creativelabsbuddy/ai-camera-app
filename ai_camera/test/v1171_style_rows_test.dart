import 'package:ai_camera/config/features_v1171.dart';
import 'package:ai_camera/models/ai_style.dart';
import 'package:ai_camera/models/style_category.dart';
import 'package:ai_camera/services/account_service.dart';
import 'package:ai_camera/services/style_catalog.dart';
import 'package:ai_camera/widgets/style_library_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

AiStyle _s(String id, String? cat, {int order = 0}) => AiStyle(
  id: id,
  name: id,
  category: 'x',
  creditCost: 2,
  uiCategory: cat,
  sortOrder: order,
);

final _styles = [
  _s('city_a', 'cities', order: 1),
  _s('city_b', 'cities', order: 2),
  _s('trend_a', 'trending', order: 3),
  _s('suit', 'appearance', order: 4),
  _s('nocat', null, order: 5), // → New
];

Widget _app({required bool rows}) => MaterialApp(
  home: Scaffold(
    body: StylesLibrary(scroll: ScrollController(), categoryRows: rows),
  ),
);

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AccountService.resetForTest();
    StyleCatalog.instance.styles.value = _styles;
  });

  test('flag on; Trending first then kPhotoCategories order; titles', () {
    expect(kStyleCategoryRows, isTrue);
    final order = photoCategoryRowOrder().map((c) => c.id).toList();
    expect(order.first, 'trending');
    expect(order.skip(1).toList(), [
      for (final c in kPhotoCategories)
        if (c.id != 'trending') c.id,
    ]);
    expect(styleSectionTitle(kPhotoCategories[1]), '🔥 Trending');
  });

  testWidgets('rows view: sections, See all opens the grid, back', (t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(rows: true));
    await _settle(t);
    // Chips row kept.
    expect(find.byKey(const ValueKey('style_category_row')), findsOneWidget);
    // Non-empty sections only; Trending above New.
    expect(
      find.byKey(const ValueKey('style_section_trending')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('style_section_new')), findsOneWidget);
    expect(find.byKey(const ValueKey('style_section_bw')), findsNothing);
    final yT = t
        .getTopLeft(find.byKey(const ValueKey('style_section_trending')))
        .dy;
    final yN = t.getTopLeft(find.byKey(const ValueKey('style_section_new'))).dy;
    expect(yT, lessThan(yN));
    expect(find.text('🔥 Trending'), findsOneWidget);
    expect(find.text('See all >'), findsWidgets);
    expect(
      find.byKey(const ValueKey('photo_row_card_trending_trend_a')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('style_card_custom')), findsOneWidget);
    // Tall portrait cards (9:16).
    final sz = t.getSize(
      find.byKey(const ValueKey('photo_row_card_trending_trend_a')),
    );
    expect(sz.height / sz.width, closeTo(16 / 9, 0.02));
    // Old grid cards not shown.
    expect(find.byKey(const ValueKey('photo_card_trend_a')), findsNothing);
    // Section See all → that category's grid.
    await t.tap(find.byKey(const ValueKey('style_section_see_all_trending')));
    await _settle(t);
    expect(find.byKey(const ValueKey('photo_card_trend_a')), findsOneWidget);
    expect(find.byKey(const ValueKey('photo_card_city_a')), findsNothing);
    expect(find.byKey(const ValueKey('style_section_trending')), findsNothing);
    // Back to all sections.
    await t.tap(find.byKey(const ValueKey('style_rows_back')));
    await _settle(t);
    expect(
      find.byKey(const ValueKey('style_section_trending')),
      findsOneWidget,
    );
  });

  testWidgets('tapping a row card returns that style', (t) async {
    StylePick? got;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => TextButton(
            onPressed: () async => got = await showStyleLibrarySheet(ctx),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await _settle(t);
    await t.tap(find.byKey(const ValueKey('photo_row_card_trending_trend_a')));
    await _settle(t);
    expect(got?.style?.id, 'trend_a');
  });

  testWidgets('flag off: old chip + grid sheet', (t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(rows: false));
    await _settle(t);
    expect(find.byKey(const ValueKey('style_section_trending')), findsNothing);
    expect(find.byKey(const ValueKey('style_rows_back')), findsNothing);
    expect(find.text('See all >'), findsNothing);
    // New grid by default (only the uncategorised style).
    expect(find.byKey(const ValueKey('photo_card_nocat')), findsOneWidget);
    expect(find.byKey(const ValueKey('photo_card_city_a')), findsNothing);
    await t.tap(find.byKey(const ValueKey('style_cat_cities')));
    await _settle(t);
    expect(find.byKey(const ValueKey('photo_card_city_a')), findsOneWidget);
    expect(find.byKey(const ValueKey('photo_card_city_b')), findsOneWidget);
    expect(find.byKey(const ValueKey('photo_card_nocat')), findsNothing);
  });
}
