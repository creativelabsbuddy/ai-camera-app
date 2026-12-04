import 'dart:io';

import 'package:ai_camera/config/features_v1171.dart';
import 'package:ai_camera/models/ai_style.dart';
import 'package:ai_camera/services/related_styles.dart';
import 'package:flutter_test/flutter_test.dart';

AiStyle s(String id, {String category = 'Travel', String? ui, int order = 0}) =>
    AiStyle(
      id: id,
      name: id,
      category: category,
      creditCost: 2,
      sortOrder: order,
      uiCategory: ui,
    );

void main() {
  final paris = s('paris', category: 'Travel', ui: 'cities', order: 1);
  final rome = s('rome', category: 'Travel', ui: 'cities', order: 2);
  final tokyo = s('tokyo', category: 'Travel', ui: 'cities', order: 3);
  final suit = s('suit', category: 'Outfit', ui: 'appearance', order: 4);
  final sherwani = s(
    'sherwani',
    category: 'Outfit',
    ui: 'appearance',
    order: 5,
  );
  final diwali = s('diwali', category: 'Festival', ui: 'trending', order: 6);
  final holi = s('holi', category: 'Festival', ui: 'trending', order: 7);
  // Same app chip as Travel, but a different admin category (fill only).
  final cityMood = s('city_mood', category: 'Mood', ui: 'cities', order: 8);
  final studio = s('studio', category: 'Portrait', ui: 'ai_photo', order: 9);
  final all = [
    paris,
    rome,
    tokyo,
    suit,
    sherwani,
    diwali,
    holi,
    cityMood,
    studio,
  ];

  test('flag on; no tags / sub-category in the data model', () {
    expect(kRelatedStyleCards, isTrue);
    expect(kRelatedStyleFillBelow, 4);
    const src = 'lib/models/ai_style.dart';
    final model = File(src).readAsStringSync();
    expect(model, contains('final String category;'));
    expect(model, contains('final String? uiCategory;'));
    expect(model, isNot(contains('final List<String> tags')));
    expect(model, isNot(contains('subCategory')));
    expect(model, isNot(contains('sub_category')));
    // LookScreen is wired; cancel behaviour is untouched.
    final look = File('lib/screens/look_screen.dart').readAsStringSync();
    expect(look, contains('relatedStyles(used: _job.style!'));
    expect(look, contains('onCancel: _cancelRun,'));
  });

  test('same admin category first; used style excluded', () {
    final out = relatedStyles(used: paris, all: all);
    expect(out.map((e) => e.id), isNot(contains('paris')));
    // Travel first (rome, tokyo), then fill with cities (city_mood) because
    // only 2 Travel siblings < fillBelow 4.
    expect(out.map((e) => e.id).toList(), ['rome', 'tokyo', 'city_mood']);
  });

  test('category match is case-insensitive; catalog order kept', () {
    final used = s('PARIS', category: 'TRAVEL', ui: 'cities');
    final out = relatedStyles(
      used: used,
      all: [
        s('b', category: 'travel', ui: 'x', order: 2),
        s('a', category: 'Travel', ui: 'x', order: 1),
        used,
      ],
    );
    expect(out.map((e) => e.id).toList(), ['b', 'a']);
  });

  test('enough same-category styles: no ui_category fill', () {
    final many = [
      s('u', category: 'Outfit', ui: 'appearance'),
      s('a', category: 'Outfit', ui: 'appearance', order: 1),
      s('b', category: 'Outfit', ui: 'appearance', order: 2),
      s('c', category: 'Outfit', ui: 'appearance', order: 3),
      s('d', category: 'Outfit', ui: 'appearance', order: 4),
      s('other', category: 'Mood', ui: 'appearance', order: 5),
    ];
    final out = relatedStyles(used: many.first, all: many);
    expect(out.map((e) => e.id).toList(), ['a', 'b', 'c', 'd']);
    expect(out, isNot(contains(many.last)));
  });

  test('too few same category: fill with same ui_category', () {
    // Festival has only holi as a sibling (1 < 4) → also add other trending.
    final trendyPortrait = s(
      'trend_port',
      category: 'Portrait',
      ui: 'trending',
      order: 10,
    );
    final out = relatedStyles(used: diwali, all: [...all, trendyPortrait]);
    expect(out.map((e) => e.id).toList(), ['holi', 'trend_port']);
  });

  test('nothing related → general list minus the used style', () {
    final lone = s('unique', category: 'OnlyMe', ui: 'unique_chip');
    final out = relatedStyles(used: lone, all: [...all, lone]);
    expect(out, hasLength(all.length));
    expect(out.map((e) => e.id), isNot(contains('unique')));
    expect(out.map((e) => e.id).toList(), all.map((e) => e.id).toList());
  });

  test('blank category does not match every blank; fill then general', () {
    final a = s('a', category: '  ', ui: '');
    final b = s('b', category: '', ui: '');
    final c = s('c', category: 'Travel', ui: 'cities');
    final out = relatedStyles(used: a, all: [a, b, c]);
    // no category, no ui chip → general list minus used
    expect(out.map((e) => e.id).toList(), ['b', 'c']);
  });

  test('flag off returns the full list unchanged (includes used)', () {
    final out = relatedStyles(used: paris, all: all, enabled: false);
    expect(out.map((e) => e.id).toList(), all.map((e) => e.id).toList());
  });
}
