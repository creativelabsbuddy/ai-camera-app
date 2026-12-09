# Basic HD (test) — on-device x4v3 tools

- `convert_x4v3.py` — realesr-general-x4v3 (BSD-3, Xintao Wang) → `x4v3_2x_t320.tflite`
  (input 1×320×320×3 float 0..1, output 1×640×640×3; cv2 INTER_LANCZOS4 /2 inside the graph,
  denoise strength 1.0 = pure x4v3 weights). Needs the `.pth` weights + tensorflow-cpu + torch.
- `parity_ref.py` — box set12 reference for steps 1–3 (needs the set7/set12 helper scripts);
  writes raw RGBA for `ai_camera/test/basic_hd_parity_test.dart`
  (`BASIC_HD_PARITY_DIR=<dir> flutter test test/basic_hd_parity_test.dart`).

Bundled: `ai_camera/android/app/src/main/assets/x4v3_2x_t320.tflite` (4.9 MB).
Runtime: TensorFlow Lite 2.16.1 (Apache-2.0): GPU delegate → NNAPI → CPU (XNNPACK).
