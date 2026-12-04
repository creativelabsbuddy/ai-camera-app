/// Store catalogue (₹). Purchases go through a [BillingService]; today only
/// the clearly-labelled TEST MODE implementation exists (no real money).
enum ProductKind { subscription, pack }

class Product {
  const Product({
    required this.id,
    required this.title,
    required this.priceInr,
    required this.credits,
    required this.kind,
  });

  final String id;
  final String title;
  final int priceInr;

  /// Credits granted (subscription: per 30-day period, no rollover).
  final int credits;
  final ProductKind kind;

  String get priceLabel => '₹$priceInr';
}

/// v11.71 FINAL catalogue (Ankush): two subscriptions + one top-up pack.
/// Mirrors enhance-server/ledger.py PRODUCTS. (Removed: pack_25, pack_60,
/// pack_140 and the ₹5 shot_1.)
const Product kProMonthly = Product(
  id: 'pro_monthly',
  title: 'Pro · 30 credits / month',
  priceInr: 99,
  credits: 30,
  kind: ProductKind.subscription,
);

const Product kProPlusMonthly = Product(
  id: 'pro_plus_monthly',
  title: 'Pro Plus · 60 credits / month',
  priceInr: 199,
  credits: 60,
  kind: ProductKind.subscription,
);

const Product kTopUp12 = Product(
  id: 'pack_12',
  title: '12 credits',
  priceInr: 49,
  credits: 12,
  kind: ProductKind.pack,
);

const List<Product> kProducts = [kProMonthly, kProPlusMonthly, kTopUp12];

Product? productById(String id) {
  for (final p in kProducts) {
    if (p.id == id) return p;
  }
  return null;
}
