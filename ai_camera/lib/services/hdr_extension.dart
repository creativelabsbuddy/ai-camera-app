import '../config/features_v1171.dart';
import '../models/capture_mode.dart';
import '../models/shoot_mode.dart';

/// v11.71: the CameraX HDR Extension is wanted only in Normal mode, Photo
/// (not Pro/AI, Night, Portrait, Macro, Pose, Document). Pure.
bool normalHdrWanted({
  required CaptureMode mode,
  required ShootMode shoot,
  required bool night,
  bool enabled = kNormalHdrExtension,
}) =>
    enabled && mode == CaptureMode.normal && shoot == ShootMode.photo && !night;

/// Native states (HdrExtension.java) after which this camera never gets HDR
/// again this run (no more camera re-opens for it).
const Set<String> kHdrNeverStates = {
  'unsupported',
  'no_analysis',
  'bind_failed',
  'error',
  'init_failed',
};

/// A camera re-open is needed to switch HDR [want] on / off.
bool hdrReopenNeeded({
  required bool want,
  required bool applied,
  required String state,
  required bool cameraRefused,
}) {
  if (want == applied) return false;
  if (want) return !cameraRefused;
  return state == 'active'; // turning off a camera that never had HDR: no-op
}
