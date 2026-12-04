import '../config/features_v1171.dart';
import '../models/ai_style.dart';

/// When fewer than this many same-[AiStyle.category] styles are found,
/// also fill with styles that share the used style's [AiStyle.uiCategory]
/// (the admin "App category" chip). There is no sub-category field.
const int kRelatedStyleFillBelow = 4;

String _cat(AiStyle s) => s.category.trim().toLowerCase();

String _ui(AiStyle s) => (s.uiCategory ?? '').trim().toLowerCase();

/// Styles to show under a Style result, ranked from the admin fields that
/// exist on [AiStyle] (no extra AI calls, no invented fields).
///
/// 1. Same admin `category` (Travel, Outfit, …), catalog order.
/// 2. Tags — skipped: the catalog / admin panel has no tags field.
/// 3. If that list is shorter than [fillBelow], fill with the same
///    `ui_category` (Cities, Appearance, …), still excluding [used] and
///    any style already added.
/// 4. If nothing related exists, the general list ([all] order) is used.
///
/// The style just used is always excluded. [enabled] false (or the feature
/// flag off) returns [all] unchanged.
List<AiStyle> relatedStyles({
  required AiStyle used,
  required List<AiStyle> all,
  bool enabled = kRelatedStyleCards,
  int fillBelow = kRelatedStyleFillBelow,
}) {
  if (!enabled) return List<AiStyle>.from(all);

  final others = [
    for (final s in all)
      if (s.id != used.id) s,
  ];
  final usedCat = _cat(used);
  final sameCat = [
    for (final s in others)
      if (usedCat.isNotEmpty && _cat(s) == usedCat) s,
  ];

  var out = List<AiStyle>.from(sameCat);
  if (out.length < fillBelow) {
    final usedUi = _ui(used);
    if (usedUi.isNotEmpty) {
      final seen = {for (final s in out) s.id};
      for (final s in others) {
        if (_ui(s) == usedUi && seen.add(s.id)) out.add(s);
      }
    }
  }
  if (out.isEmpty) return others;
  return out;
}
