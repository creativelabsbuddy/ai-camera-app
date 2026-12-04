// v11.71 FINAL credits (Ankush) — mirrors enhance-server/tests/test_v1171_credits.py.
import 'dart:convert';
import 'dart:io';

import 'package:ai_camera/config/credit_costs.dart';
import 'package:ai_camera/models/ai_style.dart';
import 'package:ai_camera/models/products.dart';
import 'package:ai_camera/models/quality_tier.dart';
import 'package:ai_camera/services/entitlements.dart';
import 'package:ai_camera/services/look_service.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final t0 = DateTime.utc(2026, 12, 5, 10);

  test('cost per photo: HD 1, style 1, custom 2, Full HD 2, Ultra HD 3', () {
    expect(
      [kCostHd, kCostLibraryStyle, kCostCustomPrompt, kCostFullHd, kCostUltraHd],
      [1, 1, 2, 2, 3],
    );
    expect(QualityTier.values.map((t) => t.credits), [1, 2, 3]);
  });

  test('no 4K tier anywhere; old "4k" id is Ultra HD', () {
    expect(QualityTier.values.map((t) => t.id), ['hd', 'full_hd', 'ultra_hd']);
    expect(QualityTier.fromId('4k'), QualityTier.ultraHd);
    expect(QualityTier.pickable('4k'), QualityTier.ultraHd);
    expect(QualityTier.ultraHd.isPremium, isTrue);
  });

  test('products: Pro 99=30, Pro Plus 199=60, top-up 49=12; nothing else', () {
    expect(
      kProducts.map((p) => (p.id, p.priceInr, p.credits, p.kind)).toList(),
      [
        ('pro_monthly', 99, 30, ProductKind.subscription),
        ('pro_plus_monthly', 199, 60, ProductKind.subscription),
        ('pack_12', 49, 12, ProductKind.pack),
      ],
    );
    for (final gone in ['pack_25', 'pack_60', 'pack_140', 'shot_1']) {
      expect(productById(gone), isNull);
    }
  });

  test('signup: 3 credits once (pack bucket) + 2 free HD a day', () {
    final s = CreditState.initial(t0);
    expect([s.freeDaily, s.packCredits, s.total(t0)], [2, 3, 5]);
    expect(kFreeDailyCredits, 2);
    // Next IST day: the daily 2 refresh, the signup 3 are not granted again.
    var u = s.copyWith(freeDaily: 0, packCredits: 3);
    u = refreshState(u, t0.add(const Duration(days: 1)));
    expect([u.freeDaily, u.packCredits], [2, 3]);
  });

  test('purchase mirrors the server: sub sets credits, top-up adds', () {
    final base = CreditState.initial(t0);
    expect(applyPurchase(base, kProMonthly, t0).subCredits, 30);
    expect(applyPurchase(base, kProPlusMonthly, t0).subCredits, 60);
    expect(applyPurchase(base, kTopUp12, t0).packCredits, 3 + 12);
  });

  test('custom prompt always 2, library style = its (server) cost, default 1', () {
    for (final t in QualityTier.values) {
      expect(LookJob(image: File('x.jpg'), customPrompt: 'p', tier: t).creditCostPerImage, 2);
    }
    final st = AiStyle.fromJson({'id': 'a', 'name': 'A', 'category': 'x'});
    expect(st.creditCost, 1);
  });

  test('bundled seed styles are 1 credit', () async {
    final j = jsonDecode(await rootBundle.loadString('assets/styles/seed_styles.json'))
        as Map<String, dynamic>;
    final costs = (j['styles'] as List).map((s) => (s as Map)['credit_cost']).toSet();
    expect(costs, {1});
  });
}
