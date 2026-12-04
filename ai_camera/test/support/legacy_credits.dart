// v11.71 test support: the ledger rules are unchanged, but the shipped
// catalogue / signup grant changed (Pro ₹99 = 30, 3 signup credits, packs
// pack_25/60/140 removed). Older tests count credits from the old numbers,
// so they use these fixtures; the real v11.71 values are asserted in
// v1171_credits_test.dart.
import 'package:ai_camera/models/products.dart';
import 'package:ai_camera/services/entitlements.dart';

const Product kLegacyPro100 = Product(
  id: 'pro_monthly',
  title: 'Pro (legacy 100)',
  priceInr: 99,
  credits: 100,
  kind: ProductKind.subscription,
);
const Product kLegacyPack25 = Product(
  id: 'pack_25',
  title: '25 credits',
  priceInr: 49,
  credits: 25,
  kind: ProductKind.pack,
);
const Product kLegacyPack60 = Product(
  id: 'pack_60',
  title: '60 credits',
  priceInr: 99,
  credits: 60,
  kind: ProductKind.pack,
);
const Product kLegacyPack140 = Product(
  id: 'pack_140',
  title: '140 credits',
  priceInr: 199,
  credits: 140,
  kind: ProductKind.pack,
);

/// A new account WITHOUT the v11.71 signup credits (2 free HD only).
CreditState legacyInitial(DateTime now) =>
    CreditState.initial(now).copyWith(packCredits: 0);
