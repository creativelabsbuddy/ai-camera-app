import 'dart:io';

import 'package:flutter/material.dart';

import '../services/basic_hd_native.dart';
import '../theme/app_theme.dart';

/// v11.71 Basic HD (test) UI: the top-bar chip, the options sheet, the
/// progress dialog and the timing result sheet.

class BasicHdOptions {
  const BasicHdOptions({this.on = true, this.skipX4v3 = false, this.backend = 'auto'});
  final bool on;
  final bool skipX4v3;
  final String backend; // auto | gpu | nnapi | cpu
  static const prefsOn = 'basic_hd_on';
  static const prefsSkip = 'basic_hd_skip_x4v3';
  static const prefsBackend = 'basic_hd_backend';
  BasicHdOptions copyWith({bool? on, bool? skipX4v3, String? backend}) =>
      BasicHdOptions(
        on: on ?? this.on,
        skipX4v3: skipX4v3 ?? this.skipX4v3,
        backend: backend ?? this.backend,
      );
}

class BasicHdChip extends StatelessWidget {
  const BasicHdChip({super.key, required this.on, required this.onTap});
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Basic HD test ${on ? 'on' : 'off'}',
      child: GestureDetector(
        key: const ValueKey('basic_hd_chip'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          decoration: BoxDecoration(
            color: on ? AppColors.success.withValues(alpha: 0.22) : null,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: on ? AppColors.success : Colors.white54,
              width: 1.4,
            ),
          ),
          child: Text(
            on ? 'Basic HD' : 'BHD off',
            style: TextStyle(
              color: on ? Colors.white : Colors.white70,
              fontSize: 12,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}

/// Options sheet. Returns the new options (or null when dismissed).
Future<BasicHdOptions?> showBasicHdOptions(
  BuildContext context,
  BasicHdOptions cur,
) {
  return showModalBottomSheet<BasicHdOptions>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    builder: (ctx) {
      var o = cur;
      return StatefulBuilder(
        builder: (ctx, set) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Basic HD (test)',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Free, on this phone. No credits, no internet. Pro photo → '
                  'Auto Tone → Denoise → Boost → x4v3 2x. Shows the time '
                  'for each step.',
                  style: TextStyle(color: AppColors.textSecondary, height: 1.35),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  key: const ValueKey('basic_hd_switch'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Use Basic HD for Pro photos'),
                  value: o.on,
                  onChanged: (v) => set(() => o = o.copyWith(on: v)),
                ),
                SwitchListTile(
                  key: const ValueKey('basic_hd_skip'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Skip x4v3 (tone + denoise + boost only)'),
                  value: o.skipX4v3,
                  onChanged: (v) => set(() => o = o.copyWith(skipX4v3: v)),
                ),
                const SizedBox(height: 4),
                const Text('x4v3 runs on', style: TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final (id, label) in const [
                      ('auto', 'Auto'),
                      ('gpu', 'GPU'),
                      ('nnapi', 'NNAPI'),
                      ('cpu', 'CPU'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: o.backend == id,
                        onSelected: (_) => set(() => o = o.copyWith(backend: id)),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    key: const ValueKey('basic_hd_done'),
                    onPressed: () => Navigator.of(ctx).pop(o),
                    child: const Text('Done'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Live progress text for the running pipeline.
class BasicHdProgressDialog extends StatelessWidget {
  const BasicHdProgressDialog({super.key, required this.status});
  final ValueNotifier<String> status;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      child: AlertDialog(
        backgroundColor: AppColors.surfaceElevated,
        title: const Text('Basic HD (test)'),
        content: Row(
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: ValueListenableBuilder<String>(
                valueListenable: status,
                builder: (_, s, _) => Text(s),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _ms(int ms) => ms >= 1000 ? '${(ms / 1000).toStringAsFixed(2)} s' : '$ms ms';

/// Timing result. [saveNote] = the gallery save message.
Future<void> showBasicHdResult(
  BuildContext context,
  BasicHdResult r,
  String saveNote,
) {
  final rows = <(String, String)>[
    ('Decode', _ms(r.decodeMs)),
    ('Auto tone', _ms(r.toneMs)),
    ('Denoise', _ms(r.denoiseMs)),
    ('Boost', _ms(r.boostMs)),
    (
      'x4v3',
      r.skippedX4v3 ? 'skipped' : '${_ms(r.x4v3Ms)}  (+ load ${_ms(r.x4v3InitMs)})',
    ),
    ('Save JPEG q95', _ms(r.saveMs)),
    ('Total', _ms(r.totalMs)),
  ];
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      key: const ValueKey('basic_hd_result'),
      backgroundColor: AppColors.surfaceElevated,
      title: const Text('Basic HD done'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(
                File(r.outPath),
                height: 180,
                cacheWidth: 720,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
            const SizedBox(height: 10),
            for (final (k, v) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        k,
                        style: TextStyle(
                          fontWeight: k == 'Total' ? FontWeight.w800 : FontWeight.w500,
                        ),
                      ),
                    ),
                    Text(
                      v,
                      style: TextStyle(
                        fontWeight: k == 'Total' ? FontWeight.w800 : FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            const Divider(height: 18),
            Text('x4v3 backend: ${r.backendLabel}${r.tiles > 0 ? ' · ${r.tiles} tiles' : ''}'),
            Text('In: ${r.inWidth} × ${r.inHeight}'),
            Text('Out: ${r.outWidth} × ${r.outHeight}'),
            if (r.fallbacks.isNotEmpty)
              Text(
                'Fallbacks: ${r.fallbacks.join('; ')}',
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
              ),
            const SizedBox(height: 6),
            Text(saveNote, style: const TextStyle(color: AppColors.success)),
            const Text(
              'Free · 0 credits · no internet',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
            ),
          ],
        ),
      ),
      actions: [
        FilledButton(
          key: const ValueKey('basic_hd_ok'),
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}
