"""Pro Night 'sharpest' pick: frames of one scene with graded motion blur
(+ shift, noise, darkness). The REAL Kotlin TileMerger.sharpnessOf must pick
an unblurred frame and rank blur levels in order."""
import os, subprocess, numpy as np
from scipy.ndimage import uniform_filter1d, shift as nd_shift
import proto as P
from kt_eval import JAVA, STD, to_yuv

def case(name, path, blurs, noise=10, dark=0.35, seed=3):
    rng = np.random.default_rng(seed)
    gt = P.load(path, 1200)
    h, w = gt.shape[0] // 2 * 2, gt.shape[1] // 2 * 2
    gt = gt[:h, :w]
    d = f"kt_runs/sharp_{name}"; os.makedirs(d, exist_ok=True)
    for k, b in enumerate(blurs):
        f = nd_shift(gt, (rng.uniform(-5, 5), rng.uniform(-5, 5), 0), order=1, mode="nearest")
        if b > 1:
            f = uniform_filter1d(f, b, axis=1 if k % 2 else 0)  # motion blur, alternating direction
        f = np.clip(f * dark + rng.normal(0, noise, f.shape), 0, 255)
        Y, U, V = to_yuv(f)
        for tag, a in (("y", Y), ("u", U), ("v", V)):
            np.clip(np.round(a), 0, 255).astype(np.uint8).tofile(f"{d}/f{k}_{tag}.raw")
    open(f"{d}/meta.txt", "w").write(f"{w} {h} {len(blurs)}")
    out = subprocess.run([JAVA, "-cp", f"kt/classes:{STD}", "HarnessKt", d, "sharpest"],
                         capture_output=True, text=True).stdout.strip()
    pick = int(out.split()[0].split("=")[1])
    scores = [float(x) for x in out.split("scores=")[1].split(",")]
    ok = blurs[pick] <= min(blurs) + 2  # least blurred (±2 px: indistinguishable on soft scenes)
    # ranking must hold whenever the blur differs by >= 4 px
    mono = all(scores[i] > scores[j] for i in range(len(blurs)) for j in range(len(blurs))
               if blurs[j] - blurs[i] >= 4)
    print(f"{name}: blurs={blurs} pick=f{pick} (blur {blurs[pick]}) ok={ok} ranked={mono} scores={scores}")
    return ok and mono

r = [
    case("coin", "/workspace/tests/coin/coin.jpg", [9, 5, 1, 15, 3, 25]),
    case("street", "/workspace/tests/flare_seedvr/input.jpg", [5, 3, 9, 1, 15, 7, 25, 3]),
    case("micro", "/workspace/tests/micro5x_real/final.jpg", [3, 1, 7, 5]),
    case("noisy", "/workspace/tests/coin/coin.jpg", [7, 3, 1, 11], noise=18, dark=0.25),
    case("all_blur", "/workspace/tests/flare_seedvr/input.jpg", [9, 15, 5, 25]),
]
print("PASS" if all(r) else "FAIL")
