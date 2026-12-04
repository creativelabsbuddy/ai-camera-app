import 'package:flutter/material.dart';

import '../config/credit_costs.dart';
import '../models/products.dart';
import '../services/entitlements.dart';
import '../theme/app_theme.dart';
import 'credit_icon.dart';

/// v11.71 redesigned Pro / credits sheet body ([kProSheetV2]). Pure: gets the
/// credit state, "now", the TEST MODE flag and a buy callback, so it can be
/// rendered in tests / screenshots without services.
class ProSheetV2 extends StatelessWidget {
  const ProSheetV2({
    super.key,
    required this.state,
    required this.now,
    required this.testMode,
    required this.onBuy,
    this.reason,
    this.busy = false,
  });

  final CreditState? state;
  final DateTime now;
  final bool testMode;

  /// Null while a purchase is running (buttons are disabled).
  final void Function(Product p) onBuy;
  final String? reason;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final s = state;
    final pro = s?.isPro(now) ?? false;
    final total = s?.total(now);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // -- header: title + balance ------------------------------------
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        pro ? 'You are Pro' : 'Credits',
                        key: const ValueKey('sheet_title'),
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                      if (pro) ...[const SizedBox(width: 8), const _ProTag()],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    pro && s?.proUntil != null
                        ? 'Active until ${_dmy(s!.proUntil!)}'
                        : 'Pay only for successful AI photos',
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
            _BalancePill(total: total),
          ],
        ),
        if (testMode) ...[const SizedBox(height: 10), const _TestBanner()],
        if (reason != null) ...[
          const SizedBox(height: 10),
          Text(
            reason!,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.proGold,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
        const SizedBox(height: 14),
        // -- balance breakdown chips ------------------------------------
        if (s != null)
          Wrap(
            key: const ValueKey('balance_chips'),
            spacing: 8,
            runSpacing: 8,
            children: [
              _BalanceChip(
                label: 'Free today',
                value: s.freeDaily,
                icon: Icons.wb_sunny_outlined,
              ),
              if (pro)
                _BalanceChip(
                  label: 'Plan',
                  value: s.subCredits,
                  icon: Icons.workspace_premium,
                  gold: true,
                ),
              _BalanceChip(
                label: 'Top-up & bonus',
                value: s.packCredits,
                icon: Icons.add_circle_outline,
              ),
            ],
          )
        else
          const Text(
            'Loading balance…',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
          ),
        const SizedBox(height: 20),
        // -- plans ------------------------------------------------------
        const _SectionTitle('Monthly plans'),
        const SizedBox(height: 10),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _PlanCard(
                  product: kProMonthly,
                  name: 'Pro',
                  pro: pro,
                  busy: busy,
                  onBuy: onBuy,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _PlanCard(
                  product: kProPlusMonthly,
                  name: 'Pro Plus',
                  badge: 'Most credits',
                  highlight: true,
                  pro: pro,
                  busy: busy,
                  onBuy: onBuy,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        const _IncludedRow(),
        const SizedBox(height: 20),
        // -- top-up -----------------------------------------------------
        const _SectionTitle('Need a few more?'),
        const SizedBox(height: 10),
        _TopUpCard(product: kTopUp12, busy: busy, onBuy: onBuy),
        const SizedBox(height: 20),
        // -- cost table -------------------------------------------------
        const _SectionTitle('What credits cost'),
        const SizedBox(height: 10),
        const _CostTable(),
        const SizedBox(height: 12),
        const Text(
          'Free: $kSignupCredits credits once at signup + $kFreeDailyCredits free HD '
          'every day (resets at midnight IST, does not add up). Normal camera, '
          'Night and Macro are free.',
          key: ValueKey('free_note'),
          style: TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
            height: 1.45,
          ),
        ),
      ],
    );
  }
}

String _dmy(DateTime d) {
  final l = d.toLocal();
  const m = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${l.day} ${m[l.month - 1]} ${l.year}';
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text.toUpperCase(),
    style: const TextStyle(
      color: AppColors.textSecondary,
      fontSize: 11.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.1,
    ),
  );
}

class _ProTag extends StatelessWidget {
  const _ProTag();

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: AppColors.proGold.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: AppColors.proGold.withValues(alpha: 0.6)),
    ),
    child: const Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.workspace_premium, size: 13, color: AppColors.proGold),
        SizedBox(width: 3),
        Text(
          'PRO',
          style: TextStyle(
            color: AppColors.proGold,
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.8,
          ),
        ),
      ],
    ),
  );
}

class _BalancePill extends StatelessWidget {
  const _BalancePill({required this.total});
  final int? total;

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('sheet_balance'),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: AppColors.proGold.withValues(alpha: 0.45)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const CreditIcon(size: 20),
        const SizedBox(width: 6),
        Text(
          total == null ? '…' : '$total',
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
        ),
      ],
    ),
  );
}

class _TestBanner extends StatelessWidget {
  const _TestBanner();

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('test_banner'),
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: Colors.orange.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: Colors.orange.withValues(alpha: 0.45)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.science_outlined, size: 13, color: Colors.orange.shade300),
        const SizedBox(width: 6),
        Flexible(
          child: Text(
            'TEST MODE · purchases are simulated, no money is charged',
            style: TextStyle(
              color: Colors.orange.shade200,
              fontWeight: FontWeight.w600,
              fontSize: 11,
            ),
          ),
        ),
      ],
    ),
  );
}

class _BalanceChip extends StatelessWidget {
  const _BalanceChip({
    required this.label,
    required this.value,
    required this.icon,
    this.gold = false,
  });

  final String label;
  final int value;
  final IconData icon;
  final bool gold;

  @override
  Widget build(BuildContext context) {
    final c = gold ? AppColors.proGold : AppColors.textSecondary;
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 7, 12, 7),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(99),
        border: Border.all(
          color: gold
              ? AppColors.proGold.withValues(alpha: 0.4)
              : Colors.white.withValues(alpha: 0.06),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: c),
          const SizedBox(width: 6),
          Text(
            label,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12.5,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '$value',
            style: TextStyle(
              color: gold ? AppColors.proGold : AppColors.textPrimary,
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.product,
    required this.name,
    required this.pro,
    required this.busy,
    required this.onBuy,
    this.badge,
    this.highlight = false,
  });

  final Product product;
  final String name;
  final bool pro;
  final bool busy;
  final void Function(Product p) onBuy;
  final String? badge;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final accent = highlight ? AppColors.proGold : AppColors.accentSoft;
    return Container(
      key: ValueKey('plan_${product.id}'),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: highlight
            ? AppColors.proGold.withValues(alpha: 0.08)
            : AppColors.card,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: highlight
              ? AppColors.proGold.withValues(alpha: 0.75)
              : Colors.white.withValues(alpha: 0.08),
          width: highlight ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              if (badge != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.proGold,
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Text(
                    badge!,
                    style: const TextStyle(
                      color: Colors.black,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  product.priceLabel,
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    color: accent,
                    height: 1.0,
                  ),
                ),
                const SizedBox(width: 3),
                const Text(
                  '/month',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const CreditIcon(size: 16),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '${product.credits} credits',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const Padding(
            padding: EdgeInsets.only(left: 21, top: 1),
            child: Text(
              'every month',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: FilledButton(
              key: ValueKey('buy_${product.id}'),
              style: FilledButton.styleFrom(
                backgroundColor: highlight
                    ? AppColors.proGold
                    : AppColors.accent,
                foregroundColor: highlight ? Colors.black : Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              onPressed: busy ? null : () => onBuy(product),
              child: Text(
                pro ? 'Renew' : 'Get $name',
                maxLines: 1,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 14,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _IncludedRow extends StatelessWidget {
  const _IncludedRow();

  static const items = [
    'AI zoom up to 100x',
    'AI filters',
    'Full style library',
    'Custom prompts',
    'No ads',
  ];

  @override
  Widget build(BuildContext context) => Wrap(
    key: const ValueKey('included'),
    spacing: 12,
    runSpacing: 6,
    children: [
      for (final t in items)
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.check_rounded, size: 15, color: AppColors.success),
            const SizedBox(width: 4),
            Text(
              t,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12.5,
              ),
            ),
          ],
        ),
    ],
  );
}

class _TopUpCard extends StatelessWidget {
  const _TopUpCard({
    required this.product,
    required this.busy,
    required this.onBuy,
  });

  final Product product;
  final bool busy;
  final void Function(Product p) onBuy;

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.card,
    borderRadius: BorderRadius.circular(18),
    child: InkWell(
      key: ValueKey('buy_${product.id}'),
      borderRadius: BorderRadius.circular(18),
      onTap: busy ? null : () => onBuy(product),
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.proGold.withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: const CreditIcon(size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${product.credits} credits',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Text(
                    'One-time top-up · never expires',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.accent,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                product.priceLabel,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CostTable extends StatelessWidget {
  const _CostTable();

  static const rows = <(String, int)>[
    ('HD photo', kCostHd),
    ('Library style', kCostLibraryStyle),
    ('Custom prompt', kCostCustomPrompt),
    ('Full HD', kCostFullHd),
    ('Ultra HD', kCostUltraHd),
  ];

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('cost_table'),
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
    decoration: BoxDecoration(
      color: AppColors.card,
      borderRadius: BorderRadius.circular(16),
    ),
    child: Column(
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0)
            Divider(height: 1, color: Colors.white.withValues(alpha: 0.06)),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(rows[i].$1, style: const TextStyle(fontSize: 14)),
                ),
                const CreditIcon(size: 14),
                const SizedBox(width: 4),
                SizedBox(
                  width: 16,
                  child: Text(
                    '${rows[i].$2}',
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    ),
  );
}
