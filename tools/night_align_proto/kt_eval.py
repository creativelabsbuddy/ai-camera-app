"""Run the REAL Kotlin TileMerger (compiled from the app source) on
synthetic bursts made from real photos; compare with the old native
global-shift merge. Metrics on RGB vs the clean reference."""
import json, os, subprocess, sys
import numpy as np
from PIL import Image
import proto as P

JAVA = "/home/box/devtools/jdk21/bin/java"
K = "/home/box/.gradle/caches/modules-2/files-2.1/org.jetbrains.kotlin/kotlin-stdlib/2.1.0"
STD = [os.path.join(dp, f) for dp, _, fs in os.walk(K) for f in fs if f.endswith(".jar")][0]


def to_yuv(rgb):
    R, G, B = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    Y = 0.299 * R + 0.587 * G + 0.114 * B
    U = 128 - 0.168736 * R - 0.331264 * G + 0.5 * B
    V = 128 + 0.5 * R - 0.418688 * G - 0.081312 * B
    return Y, U[::2, ::2], V[::2, ::2]


def from_yuv(Y, U, V):
    U = np.repeat(np.repeat(U, 2, 0), 2, 1)[:Y.shape[0], :Y.shape[1]] - 128
    V = np.repeat(np.repeat(V, 2, 0), 2, 1)[:Y.shape[0], :Y.shape[1]] - 128
    return np.clip(np.stack([Y + 1.402 * V, Y - 0.344136 * U - 0.714136 * V, Y + 1.772 * U], -1), 0, 255)


def run(name, path, long=1200, seed=7, **kw):
    P.rng = np.random.default_rng(seed)
    gt = P.load(path, long)
    if max(gt.shape[:2]) < long:  # upscale for a big-frame test
        s = long / max(gt.shape[:2])
        gt = np.asarray(Image.fromarray(gt.astype(np.uint8)).resize(
            (round(gt.shape[1] * s), round(gt.shape[0] * s)), Image.LANCZOS)).astype(np.float32)
    h, w = gt.shape[0] // 2 * 2, gt.shape[1] // 2 * 2
    gt = gt[:h, :w]
    frames, clean = P.make_burst(gt, **kw)
    d = f"kt_runs/{name}"
    os.makedirs(d, exist_ok=True)
    for k, f in enumerate(frames):
        Y, U, V = to_yuv(f)
        for tag, a in (("y", Y), ("u", U), ("v", V)):
            np.clip(np.round(a), 0, 255).astype(np.uint8).tofile(f"{d}/f{k}_{tag}.raw")
    open(f"{d}/meta.txt", "w").write(f"{w} {h} {len(frames)}")
    cY, cU, cV = to_yuv(clean)
    clean_rt = from_yuv(cY, cU, cV)
    m = P.edge_mask(clean_rt)
    res = {}
    imgs = []
    for mode in ("global", "tile"):
        out = subprocess.run([JAVA, "-cp", f"kt/classes:{STD}", "HarnessKt", d, mode],
                             capture_output=True, text=True, timeout=600)
        log = out.stdout.strip().splitlines()
        Y = np.fromfile(f"{d}/out_{mode}_y.raw", np.uint8).reshape(h, w).astype(np.float32)
        U = np.fromfile(f"{d}/out_{mode}_u.raw", np.uint8).reshape(h // 2, w // 2).astype(np.float32)
        V = np.fromfile(f"{d}/out_{mode}_v.raw", np.uint8).reshape(h // 2, w // 2).astype(np.float32)
        rgb = from_yuv(Y, U, V)
        res[mode] = dict(psnr=round(float(P.psnr(rgb, clean_rt)), 2),
                         sharp=round(float(P.sharp_ratio(rgb, clean_rt, m)), 3),
                         ghost99=round(P.ghost_score(rgb, clean_rt, m), 1), log=log)
        imgs.append(np.clip(rgb / 0.35, 0, 255)[h // 4:h // 4 + 300, w // 4:w // 4 + 400])
    Y, U, V = to_yuv(frames[0]); r0 = from_yuv(Y, U, V)
    res["ref_only"] = dict(psnr=round(float(P.psnr(r0, clean_rt)), 2),
                           sharp=round(float(P.sharp_ratio(r0, clean_rt, m)), 3),
                           ghost99=round(P.ghost_score(r0, clean_rt, m), 1))
    imgs.append(np.clip(clean_rt / 0.35, 0, 255)[h // 4:h // 4 + 300, w // 4:w // 4 + 400])
    Image.fromarray(np.concatenate(imgs, 1).astype(np.uint8)).save(f"out/kt_{name}.jpg", quality=92)
    for f in os.listdir(d):
        if f.endswith(".raw"):
            os.remove(os.path.join(d, f))
    return res


CASES = [
    ("coin_shake", "/workspace/tests/coin/coin.jpg", {}),
    ("street_shake", "/workspace/tests/flare_seedvr/input.jpg", {}),
    ("micro_shake", "/workspace/tests/micro5x_real/final.jpg", {}),
    ("street_strong", "/workspace/tests/flare_seedvr/input.jpg", dict(shake=2.0)),
    ("street_noisy", "/workspace/tests/flare_seedvr/input.jpg", dict(sigma=18.0)),
    ("street_static", "/workspace/tests/flare_seedvr/input.jpg", dict(shake=0.0, moving=False, bad=False)),
    ("big_2400_rot", "/workspace/tests/flare_seedvr/input.jpg", dict(long=2400, shake=1.6)),
    ("coin_10frames", "/workspace/tests/coin/coin.jpg", dict(n=10, seed=11)),
]

if __name__ == "__main__":
    sel = sys.argv[1:]
    allr = {}
    for name, p, kw in CASES:
        if sel and name not in sel:
            continue
        kw = dict(kw)
        long = kw.pop("long", 1200)
        seed = kw.pop("seed", 7)
        r = run(name, p, long=long, seed=seed, **kw)
        allr[name] = r
        print(name, json.dumps({k: {kk: vv for kk, vv in v.items() if kk != "log"} for k, v in r.items()}))
        print("   tile log:", r["tile"]["log"])
        sys.stdout.flush()
    json.dump(allr, open("out/kt_results.json", "w"), indent=1)
