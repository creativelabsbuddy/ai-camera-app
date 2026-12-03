# v11.71 Night tile alignment — offline tests

Synthetic bursts from real photos (hand shake shift + rotation, a moving
patch, one motion-blurred frame, sensor noise, dark) → the REAL app Kotlin
(`ai_camera/android/.../TileAlign.kt`, compiled on the JVM by `kt/build.sh`)
vs the v11.70 one-shift merge. `kt_eval.py` → `kt_results.json`
(PSNR, edge sharpness vs clean = 1.0, ghost99 = 99th pct error near edges).
`sharpest_eval.py` checks the Pro Night sharpest-frame pick.
Paths inside the scripts point at /workspace/ab12-multiframe (box) and the
test photos under /workspace/tests. No phone bursts were available.
