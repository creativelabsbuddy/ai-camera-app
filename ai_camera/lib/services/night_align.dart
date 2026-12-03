import '../config/features_v1171.dart';

/// v11.71 native night alignment for a burst ("align" on ai_camera/night):
/// Pro Night → "sharpest" (one frame, no merge), Normal Night → "tile",
/// else the v11.70 "global" merge.
String nightAlignFor({
  required bool pro,
  bool tile = kNightTileAlign,
  bool sharpest = kProNightSharpestFrame,
}) {
  if (pro) return sharpest ? 'sharpest' : 'global';
  return tile ? 'tile' : 'global';
}

/// Night note on the preview for a native result.
String nightNoteFor({
  required int used,
  required int offered,
  required String align,
  bool manual = false,
}) {
  final exp = manual ? ' · long exposure' : '';
  if (align == 'sharpest') {
    return offered > 1
        ? 'Night · sharpest of $offered frames$exp'
        : 'Night$exp';
  }
  return used > 1 ? 'Night · $used frames merged$exp' : 'Night';
}
