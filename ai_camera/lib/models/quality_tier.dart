import '../config/credit_costs.dart';
import '../config/features_v1170.dart';
import '../config/features_v1171.dart';

/// Output quality the user pre-selects (persistent top badge). Cost depends
/// ONLY on the tier — zoom never forces a higher tier or extra credits.
///
/// Mapping to OpenRouter Flare params:
/// | tier     | credits | quality | resolution | target long side |
/// |----------|---------|---------|------------|------------------|
/// | HD       | 1       | low     | 1K         | ~1K  (≥1024)     |
/// | Full HD  | 2       | medium  | 1.5K       | ~2K  (≥1920)     |
/// | Ultra HD | 3       | high    | 2K         | ~2.5K (≥2560)    |
///
/// v11.65: Flare always returns ~1.5K whatever the resolution param, so:
/// HD = the Flare image as-is (no upscale); Full HD / Ultra HD = Flare, then
/// Real-ESRGAN 2x (Runware `runware:504@1`), then resized to exactly
/// [upscaleLongSide] (1920 / 2560). If the upscale fails the Flare image is
/// resized instead (never fails / refunds the shot). v11.71: there is no 4K
/// tier any more; an old stored / wire '4k' maps to Ultra HD ([fromId]).
enum QualityTier {
  hd('hd', 'HD', kCostHd, 'low', '1K', 1024, '~1K', 'HD'),
  fullHd('full_hd', 'Full HD', kCostFullHd, 'medium', '1.5K', 1920, '~2K', 'FHD'),
  ultraHd('ultra_hd', 'Ultra HD', kCostUltraHd, 'high', '2K', 2560, '~2.5K', 'UHD');

  const QualityTier(
    this.id,
    this.label,
    this.credits,
    this.flareQuality,
    this.flareResolution,
    this.minLongSide,
    this.targetLabel,
    this.shortLabel,
  );

  /// Stable wire / prefs id (shared with enhance-server).
  final String id;

  /// User-facing name (kept in English: HD, Full HD, Ultra HD).
  final String label;
  final int credits;
  final String flareQuality;
  final String flareResolution;
  final int minLongSide;
  final String targetLabel;

  /// Compact top-right chip text (Samsung "12M" style): HD / FHD / UHD.
  final String shortLabel;

  /// v11.65 final long side after the Real-ESRGAN 2x upscale; null = HD
  /// (delivered as Flare returned it).
  int? get upscaleLongSide => switch (this) {
    hd => null,
    fullHd => 1920,
    ultraHd => 2560,
  };

  /// Ultra HD — covered by the one-time "premium quality" starter trial.
  bool get isPremium => this == ultraHd;

  static const prefsKey = 'quality_tier';

  /// v11.39 main picker: HD / Full HD / Ultra HD (no 4K).
  static const picker = [hd, fullHd, ultraHd];

  /// v11.71 tiers shown in the quality sheet: the v11.69 [picker], or with
  /// the single tier + [kUhdTier] HD / Ultra HD (UHD).
  static List<QualityTier> get activePicker =>
      kSingleEnhanceTier ? (kUhdTier ? const [hd, ultraHd] : const [hd]) : picker;

  /// v11.71: the quality chip is shown (v11.69 tiers, or the UHD tier on).
  static bool get chipVisible => !kSingleEnhanceTier || kUhdTier;

  /// Saved / old ids → a pickable tier (old "4k" → Ultra HD).
  static QualityTier pickable(String? id) => fromId(id);

  /// v11.71: the old "4k" id (saved prefs, old wire) is Ultra HD now.
  static QualityTier fromId(String? id) => id == '4k'
      ? QualityTier.ultraHd
      : QualityTier.values.firstWhere(
          (t) => t.id == id,
          orElse: () => QualityTier.hd,
        );
}

/// v11.70: the tier a Pro AI enhance really uses. With [kSingleEnhanceTier]
/// every tier (old saved Full HD / Ultra HD too) is the one HD tier:
/// Flare low, 1 credit, no upscale.
/// v11.71 [kUhdTier]: Ultra HD stays Ultra HD — the HD
/// enhance, then fal SeedVR2 2x; everything else is the HD tier.
QualityTier enhanceTierFor(QualityTier t) {
  if (!kSingleEnhanceTier) return t;
  if (kUhdTier && t.isPremium) return QualityTier.ultraHd;
  return QualityTier.hd;
}

/// v11.71: the tier the image MODEL renders at. With [kUhdTier] an Ultra
/// HD job renders as HD (Flare / Sunburst low 1K) and SeedVR2 does the 2x.
QualityTier renderTierFor(QualityTier t) =>
    kSingleEnhanceTier && kUhdTier && t.isPremium ? QualityTier.hd : t;

/// v11.71: an Ultra HD job that gets the fal SeedVR2 2x step.
bool isUhdJob(QualityTier t) => kSingleEnhanceTier && kUhdTier && t.isPremium;
