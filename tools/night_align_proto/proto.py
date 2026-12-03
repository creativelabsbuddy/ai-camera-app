"""AB-12 item 13: offline proof for tile-based multiframe alignment.
Synthetic bursts made from REAL photos (shake: sub-pixel shift + small
rotation/scale, a moving object, noise, one blurred/mismatched frame).
Methods: ref only | global shift (current app) | tile align (new)."""
import json, sys
import numpy as np
from PIL import Image
from scipy import ndimage as ndi

rng = np.random.default_rng(7)


def load(p, long=1200):
    im = Image.open(p).convert("RGB")
    s = long / max(im.size)
    if s < 1:
        im = im.resize((round(im.width * s), round(im.height * s)), Image.LANCZOS)
    return np.asarray(im).astype(np.float32)


def luma(a):
    return a[..., 0] * 0.299 + a[..., 1] * 0.587 + a[..., 2] * 0.114


def warp(img, dx, dy, rot_deg, scale):
    """Frame k sees the scene moved by (dx,dy), rotated, scaled about centre."""
    h, w = img.shape[:2]
    th = np.deg2rad(rot_deg)
    c, s = np.cos(th) * scale, np.sin(th) * scale
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    cx, cy = w / 2, h / 2
    # output pixel (x,y) samples input at inverse transform
    X = xx - cx - dx
    Y = yy - cy - dy
    inv = 1.0 / (scale * scale)
    sx = (c * X + s * Y) * inv + cx
    sy = (-s * X + c * Y) * inv + cy
    out = np.stack([ndi.map_coordinates(img[..., ch], [sy, sx], order=3, mode="reflect")
                    for ch in range(3)], -1)
    return out


def make_burst(gt, n=8, sigma=10.0, dark=0.35, moving=True, bad=True, shake=1.0):
    clean = gt * dark
    h, w = clean.shape[:2]
    frames, cleans = [], []
    oy, ox = h // 3, w // 3  # moving object patch
    patch = clean[oy:oy + h // 6, ox:ox + w // 6].copy()
    for k in range(n):
        if k == 0:
            dx = dy = rot = 0.0
            sc = 1.0
        else:
            dx, dy = rng.uniform(-6, 6, 2) * shake
            rot = rng.uniform(-0.5, 0.5) * shake
            sc = 1 + rng.uniform(-0.003, 0.003) * shake
        f = warp(clean, dx, dy, rot, sc)
        if moving:  # an object that moves between frames (in ref coords)
            mx = int(ox + 4 * k)
            f[oy:oy + patch.shape[0], mx:mx + patch.shape[1]] = patch[:, :max(0, min(patch.shape[1], w - mx))]
        if bad and k == n - 1:  # one frame with strong motion blur
            f = ndi.uniform_filter1d(f, 25, axis=1)
        if k == 0:
            cleans.append(f.copy())
        noisy = f + rng.normal(0, sigma, f.shape)
        frames.append(np.clip(noisy, 0, 255).astype(np.float32))
    return frames, cleans[0]


# ---------------------------------------------------------------- global (current app)
def sad_shift(ref, f, cx, cy, r):
    best = (1e18, 0, 0)
    h, w = ref.shape
    m = r + 1
    R = ref[m:h - m, m:w - m]
    for dy in range(cy - r, cy + r + 1):
        for dx in range(cx - r, cx + r + 1):
            F = np.roll(np.roll(f, -dy, 0), -dx, 1)[m:h - m, m:w - m]
            e = np.abs(R - F).mean()
            if e < best[0]:
                best = (e, dx, dy)
    return best


def global_shift(refl, fl):
    a = ndi.zoom(refl, 0.25, order=1); b = ndi.zoom(fl, 0.25, order=1)
    _, dx, dy = sad_shift(a, b, 0, 0, 5)
    _, dx, dy = sad_shift(refl, fl, dx * 4, dy * 4, 3)
    return dx, dy


def shift_img(f, dx, dy):
    return np.stack([ndi.shift(f[..., c], (-dy, -dx), order=1, mode="nearest") for c in range(3)], -1)


def merge_global(frames):
    ref = frames[0]
    refl = luma(ref)
    acc, cnt = ref.copy(), np.ones(ref.shape[:2], np.float32)
    for f in frames[1:]:
        dx, dy = global_shift(refl, luma(f))
        g = shift_img(f, dx, dy)
        ok = (np.abs(g - ref).max(-1) <= 48)  # app's kMergeGhostTol
        acc += g * ok[..., None]
        cnt += ok
    return acc / cnt[..., None]


# ---------------------------------------------------------------- tile align (new)
TILE = 32
SEARCH = 4


def noise_sigma(l):
    """Robust noise sigma: residual to the 3x3 mean in the flattest 30 %."""
    r = l - ndi.uniform_filter(l, 3)
    g = ndi.uniform_filter(np.abs(ndi.sobel(ndi.uniform_filter(l, 3), 0)) +
                           np.abs(ndi.sobel(ndi.uniform_filter(l, 3), 1)), 7)
    flat = g <= np.percentile(g, 30)
    mad = np.median(np.abs(r[flat] - np.median(r[flat])))
    return float(mad * 1.4826 / np.sqrt(1 - 1 / 9))


def sharpness(l, ref_l=None):
    """Directional detail energy above the noise floor: per 16x16 block the
    mean |dx| and |dy| (on a 3x3-smoothed proxy); the noise floor is the
    flattest blocks' level; returns min(x, y) energy over the most detailed
    blocks (motion blur kills one direction)."""
    s = ndi.uniform_filter(l, 3)
    gx = np.abs(np.diff(s, axis=1))[:-1, :]
    gy = np.abs(np.diff(s, axis=0))[:, :-1]
    b = 16
    h, w = gx.shape[0] // b * b, gx.shape[1] // b * b
    bx = gx[:h, :w].reshape(h // b, b, w // b, b).mean((1, 3))
    by = gy[:h, :w].reshape(h // b, b, w // b, b).mean((1, 3))
    tot = bx + by
    flat = tot <= np.percentile(tot, 20)
    top = tot >= np.percentile(tot, 80)
    ex = bx[top].mean() - bx[flat].mean()
    ey = by[top].mean() - by[flat].mean()
    return float(max(1e-6, min(ex, ey)))


def tile_flow(refl, fl, gdx, gdy, tile=TILE, search=SEARCH):
    """Per-tile sub-pixel shift (around the global one) + match error."""
    h, w = refl.shape
    ny, nx = h // tile, w // tile
    flow = np.zeros((ny, nx, 2), np.float32)
    err = np.zeros((ny, nx), np.float32)
    pad = search + abs(int(gdx)) + abs(int(gdy)) + 2
    fp = np.pad(fl, pad, mode="edge")
    rb = ndi.uniform_filter(refl, 3)
    fb = ndi.uniform_filter(fp, 3)
    for ty in range(ny):
        for tx in range(nx):
            y0, x0 = ty * tile, tx * tile
            R = rb[y0:y0 + tile, x0:x0 + tile]
            E = np.empty((2 * search + 1, 2 * search + 1), np.float32)
            for j, dy in enumerate(range(-search, search + 1)):
                for i, dx in enumerate(range(-search, search + 1)):
                    yy, xx = y0 + pad + gdy + dy, x0 + pad + gdx + dx
                    F = fb[yy:yy + tile, xx:xx + tile]
                    E[j, i] = np.abs(R - F).mean()
            j, i = np.unravel_index(np.argmin(E), E.shape)
            sx = sy = 0.0
            if 0 < i < 2 * search and 0 < j < 2 * search:
                a, b, c = E[j, i - 1], E[j, i], E[j, i + 1]
                d = a - 2 * b + c
                sx = 0.5 * (a - c) / d if d > 1e-6 else 0.0
                a, b, c = E[j - 1, i], E[j, i], E[j + 1, i]
                d = a - 2 * b + c
                sy = 0.5 * (a - c) / d if d > 1e-6 else 0.0
            flow[ty, tx] = (gdx + i - search + np.clip(sx, -.5, .5), gdy + j - search + np.clip(sy, -.5, .5))
            err[ty, tx] = E[j, i]
    return flow, err


def merge_tiles(frames, tile=TILE, accept_k=2.5, min_tiles=0.5, return_stats=False,
                min_sharp=0.7):
    """Overlapping raised-cosine tiles (stride tile/2): every tile of every
    frame aligned on its own (global → ±SEARCH px, sub-pixel), tiles whose
    error is beyond the noise-expected level are DROPPED (ref only there),
    frames with < min_tiles matched are dropped entirely; per-pixel ghost
    check against a smoothed ref. Ref always contributes."""
    ref = frames[0]
    refl = luma(ref)
    sig = noise_sigma(refl)
    h, w = refl.shape
    # window for half-overlapped tiles: separable raised cosine sums to 1
    st = tile // 2
    win1 = 0.5 - 0.5 * np.cos(2 * np.pi * (np.arange(tile) + 0.5) / tile)
    win = np.outer(win1, win1).astype(np.float32)
    acc = np.zeros_like(ref)
    wsum = np.zeros((h, w), np.float32)
    refs = ndi.uniform_filter(ref, (3, 3, 1))
    stats = []
    # ref contribution (weight 1 everywhere)
    acc += ref
    wsum += 1.0
    ref_sharp = sharpness(refl)
    for f in frames[1:]:
        fl = luma(f)
        if sharpness(fl) < min_sharp * ref_sharp:  # blurred frame → dropped
            stats.append("blurry")
            continue
        gdx, gdy = global_shift(refl, fl)
        fspl = [ndi.spline_filter(f[..., c], order=3) for c in range(3)]
        # tile grid with stride st: compute flow on a grid of tiles offset by 0 and st
        used_t, tot_t = 0, 0
        contrib = np.zeros_like(ref)
        cw = np.zeros((h, w), np.float32)
        for oy in (0, st):
            for ox in (0, st):
                sub_ref = refl[oy:, ox:]
                sub_f = fl[oy:, ox:]
                flow, err = tile_flow(sub_ref, sub_f, int(gdx), int(gdy), tile)
                # noise-adaptive acceptance: E|a-b| of two box3 noisy samples
                # ≈ 1.128*sqrt(2)*sig/3 ; plus texture slack from ref gradient
                base = 0.798 * np.sqrt(2) * sig / 3.0
                ny, nx = err.shape
                for ty in range(ny):
                    for tx in range(nx):
                        y0, x0 = oy + ty * tile, ox + tx * tile
                        R = refl[y0:y0 + tile, x0:x0 + tile]
                        gy, gx = np.gradient(ndi.uniform_filter(R, 3))
                        tex = float(np.mean(np.abs(gx) + np.abs(gy)))
                        thr = accept_k * base + 0.06 * tex
                        tot_t += 1
                        if err[ty, tx] > thr:
                            continue
                        used_t += 1
                        dx, dy = flow[ty, tx]
                        yy, xx = np.mgrid[y0:y0 + tile, x0:x0 + tile].astype(np.float32)
                        T = np.stack([ndi.map_coordinates(fspl[c], [yy + dy, xx + dx], order=3, mode="nearest", prefilter=False)
                                      for c in range(3)], -1)
                        # per-pixel ghost check vs smoothed ref
                        d = np.abs(T - refs[y0:y0 + tile, x0:x0 + tile]).max(-1)
                        a_, b_ = 2.5 * sig * 1.06 + 4, 4.5 * sig * 1.06 + 8
                        okp = np.clip((b_ - d) / (b_ - a_), 0, 1).astype(np.float32)
                        ww = win * okp
                        contrib[y0:y0 + tile, x0:x0 + tile] += T * ww[..., None]
                        cw[y0:y0 + tile, x0:x0 + tile] += ww
        frac = used_t / max(1, tot_t)
        keep = frac >= min_tiles
        stats.append(round(frac, 3))
        if keep:
            acc += contrib
            wsum += cw
    out = acc / wsum[..., None]
    return (out, stats, sig) if return_stats else out


# ---------------------------------------------------------------- metrics
def psnr(a, b):
    m = np.mean((a - b) ** 2)
    return 10 * np.log10(255 ** 2 / m)


def edge_mask(gt):
    l = luma(gt)
    g = np.hypot(ndi.sobel(l, 0), ndi.sobel(l, 1))
    return g > np.percentile(g, 90)


def sharp_ratio(img, gt, m):
    """Gradient energy on GT edges vs GT (1.0 = as sharp as the clean frame,
    <1 blur / double edges smear, >1 residual noise)."""
    def ge(x):
        l = luma(ndi.gaussian_filter(x, (1, 1, 0)))
        return np.hypot(ndi.sobel(l, 0), ndi.sobel(l, 1))[m].mean()
    return ge(img) / ge(gt)


def ghost_score(img, gt, m):
    """99th percentile abs error on edge pixels (double edges show up here)."""
    return float(np.percentile(np.abs(img - gt).max(-1)[m], 99))


def evaluate(name, gt_path, **kw):
    gt = load(gt_path)
    frames, clean = make_burst(gt, **kw)
    m = edge_mask(clean)
    res = {}
    outs = {"ref_only": frames[0], "global": merge_global(frames)}
    t, stats, sig = merge_tiles(frames, return_stats=True)
    outs["tile"] = t
    for k, v in outs.items():
        res[k] = dict(psnr=round(float(psnr(v, clean)), 2), sharp=round(float(sharp_ratio(v, clean, m)), 3),
                      ghost99=round(ghost_score(v, clean, m), 1))
    res["tile_frames_matched"] = stats
    res["sigma_est"] = round(sig, 2)
    # save crops (moving object + an edge area) x3 brightness for viewing
    h, w = clean.shape[:2]
    crops = []
    for k in ["ref_only", "global", "tile"]:
        v = np.clip(outs[k] / 0.35, 0, 255)[h // 4:h // 4 + 300, w // 4:w // 4 + 400]
        crops.append(v)
    crops.append(np.clip(clean / 0.35, 0, 255)[h // 4:h // 4 + 300, w // 4:w // 4 + 400])
    Image.fromarray(np.concatenate(crops, 1).astype(np.uint8)).save(f"out/{name}.jpg", quality=92)
    return res


if __name__ == "__main__":
    cases = [
        ("coin_shake", "/workspace/tests/coin/coin.jpg", dict()),
        ("street_shake", "/workspace/tests/flare_seedvr/input.jpg", dict()),
        ("micro_shake", "/workspace/tests/micro5x_real/final.jpg", dict()),
        ("street_strong_shake", "/workspace/tests/flare_seedvr/input.jpg", dict(shake=2.0)),
        ("street_noisy", "/workspace/tests/flare_seedvr/input.jpg", dict(sigma=18.0)),
        ("street_static", "/workspace/tests/flare_seedvr/input.jpg", dict(shake=0.0, moving=False, bad=False)),
    ]
    sel = sys.argv[1:] or [c[0] for c in cases]
    allr = {}
    for name, p, kw in cases:
        if name not in sel:
            continue
        r = evaluate(name, p, **kw)
        allr[name] = r
        print(name, json.dumps(r), flush=True)
    json.dump(allr, open("out/results.json", "w"), indent=1)


# ---------------------------------------------------------------- variant D (native-friendly)
def half(l):
    h, w = l.shape[0] // 2 * 2, l.shape[1] // 2 * 2
    return l[:h, :w].reshape(h // 2, 2, w // 2, 2).mean((1, 3))


def merge_tiles_d(frames, tile=32, search_h=3, accept_k=2.5, min_tiles=0.5, min_sharp=0.7,
                  return_stats=False):
    """Native-friendly: flow per NON-overlapping 32-px tile, searched on a
    half-res proxy (16-px tile, global ±3 half-px, sub-pixel), shift field
    bilinear between tile centres, bilinear sampling, integer per-pixel
    counts (tile rejected → 0, per-pixel ghost → 0)."""
    ref = frames[0]
    refl = luma(ref)
    sig = noise_sigma(refl)
    h, w = refl.shape
    rh = half(refl)
    refs = ndi.uniform_filter(ref, (3, 3, 1))
    acc = ref.copy()
    cnt = np.ones((h, w), np.float32)
    ref_sharp = sharpness(refl)
    stats = []
    th = tile // 2
    ny, nx = h // tile, w // tile
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    for f in frames[1:]:
        fl = luma(f)
        if sharpness(fl) < min_sharp * ref_sharp:
            stats.append("blurry")
            continue
        gdx, gdy = global_shift(refl, fl)
        fh = half(fl)
        flow_h, err = tile_flow(rh, fh, int(round(gdx / 2)), int(round(gdy / 2)), th, search_h)
        flow = flow_h * 2.0
        sig_h = sig / 2.0  # half-res averaging of 4 px
        base = 0.798 * np.sqrt(2) * sig_h / 3.0
        ok = np.zeros((ny, nx), bool)
        for ty in range(min(ny, err.shape[0])):
            for tx in range(min(nx, err.shape[1])):
                R = rh[ty * th:(ty + 1) * th, tx * th:(tx + 1) * th]
                gy_, gx_ = np.gradient(ndi.uniform_filter(R, 3))
                tex = float(np.mean(np.abs(gx_) + np.abs(gy_)))
                ok[ty, tx] = err[ty, tx] <= accept_k * base + 0.06 * tex
        frac = ok.mean()
        stats.append(round(float(frac), 3))
        if frac < min_tiles:
            continue
        # smooth shift field: bilinear between tile centres
        cy = (yy - th + 0.5) / tile
        cx = (xx - th + 0.5) / tile
        fx = ndi.map_coordinates(flow[..., 0], [cy, cx], order=1, mode="nearest")
        fy = ndi.map_coordinates(flow[..., 1], [cy, cx], order=1, mode="nearest")
        S = np.stack([ndi.map_coordinates(f[..., c], [yy + fy, xx + fx], order=1, mode="nearest")
                      for c in range(3)], -1)
        # feathered tile acceptance: bilinear between tile centres, a tile
        # counts only where it AND its neighbours toward that pixel matched
        # → weight ramps 0..8 (integer, ShortArray-friendly natively)
        okf = ndi.map_coordinates(ok.astype(np.float32), [cy, cx], order=1, mode="nearest")
        wq = np.floor(np.clip(2 * okf - 1, 0, 1) * 8 + 1e-4)  # 0 at a rejected border
        own = np.zeros((h, w), bool)
        tm = np.kron(ok, np.ones((tile, tile), bool))
        own[:tm.shape[0], :tm.shape[1]] = tm
        wq = wq * own
        d = np.abs(S - refs).max(-1)
        wq = wq * (d <= 3.5 * sig * 1.06 + 6)
        acc += S * (wq[..., None] / 8.0)
        cnt += wq / 8.0
    out = acc / cnt[..., None]
    return (out, stats, sig) if return_stats else out


def evaluate_d(name, gt_path, **kw):
    global rng
    rng = np.random.default_rng(7)
    gt = load(gt_path)
    frames, clean = make_burst(gt, **kw)
    m = edge_mask(clean)
    t, stats, sig = merge_tiles_d(frames, return_stats=True)
    r = dict(psnr=round(float(psnr(t, clean)), 2), sharp=round(float(sharp_ratio(t, clean, m)), 3),
             ghost99=round(ghost_score(t, clean, m), 1), frames=stats)
    h, w = clean.shape[:2]
    Image.fromarray(np.clip(t / 0.35, 0, 255)[h // 4:h // 4 + 300, w // 4:w // 4 + 400].astype(np.uint8)).save(
        f"out/{name}_D.jpg", quality=92)
    return r


def merge_tiles_e(frames, tile=32, search_h=3, accept_k=2.5, min_tiles=0.5, min_sharp=0.7,
                  return_stats=False):
    """EXACT native design: like D (tile flow on half-res proxy, smooth
    shift field, bilinear sampling) but a rejected / ghost pixel is filled
    with the REFERENCE pixel, feathered: out += w*frame + (1-w)*ref, so every
    pixel keeps the same frame count (NightMerge.finish unchanged)."""
    ref = frames[0]
    refl = luma(ref)
    sig = noise_sigma(refl)
    h, w = refl.shape
    rh = half(refl)
    refls = ndi.uniform_filter(refl, 3)
    acc = ref.copy()
    n = 1
    ref_sharp = sharpness(refl)
    stats = []
    th = tile // 2
    ny, nx = h // tile, w // tile
    yy, xx = np.mgrid[0:h, 0:w].astype(np.float32)
    cy = (yy - th + 0.5) / tile
    cx = (xx - th + 0.5) / tile
    for f in frames[1:]:
        fl = luma(f)
        if sharpness(fl) < min_sharp * ref_sharp:
            stats.append("blurry")
            continue
        gdx, gdy = global_shift(refl, fl)
        fh = half(fl)
        flow_h, err = tile_flow(rh, fh, int(round(gdx / 2)), int(round(gdy / 2)), th, search_h)
        flow = flow_h * 2.0
        base = 0.798 * np.sqrt(2) * (sig / 2.0) / 3.0
        ok = np.zeros(err.shape, bool)
        for ty in range(err.shape[0]):
            for tx in range(err.shape[1]):
                R = rh[ty * th:(ty + 1) * th, tx * th:(tx + 1) * th]
                gy_, gx_ = np.gradient(ndi.uniform_filter(R, 3))
                tex = float(np.mean(np.abs(gx_) + np.abs(gy_)))
                ok[ty, tx] = err[ty, tx] <= accept_k * base + 0.06 * tex
        frac = ok.mean()
        stats.append(round(float(frac), 3))
        if frac < min_tiles:
            continue
        fx = ndi.map_coordinates(flow[..., 0], [cy, cx], order=1, mode="nearest")
        fy = ndi.map_coordinates(flow[..., 1], [cy, cx], order=1, mode="nearest")
        S = np.stack([ndi.map_coordinates(f[..., c], [yy + fy, xx + fx], order=1, mode="nearest")
                      for c in range(3)], -1)
        okf = ndi.map_coordinates(ok.astype(np.float32), [cy, cx], order=1, mode="nearest")
        wt = np.clip(2 * okf - 1, 0, 1)
        # ghost test on 3x3-smoothed LUMA of both (noise σ/3, edges consistent)
        d = np.abs(ndi.uniform_filter(luma(S), 3) - refls)
        a_ = 3.0 * sig * np.sqrt(2) / 3 + 3
        b_ = 2 * a_ + 4
        wt = wt * np.clip((b_ - d) / (b_ - a_), 0, 1)
        wt = np.floor(wt * 8 + 1e-4) / 8.0  # native: integer 0..8
        acc += S * wt[..., None] + ref * (1 - wt[..., None])
        n += 1
    out = acc / n
    return (out, stats, sig) if return_stats else out


def evaluate_e(name, gt_path, **kw):
    global rng
    rng = np.random.default_rng(7)
    gt = load(gt_path)
    frames, clean = make_burst(gt, **kw)
    m = edge_mask(clean)
    t, stats, sig = merge_tiles_e(frames, return_stats=True)
    r = dict(psnr=round(float(psnr(t, clean)), 2), sharp=round(float(sharp_ratio(t, clean, m)), 3),
             ghost99=round(ghost_score(t, clean, m), 1), frames=stats)
    h, w = clean.shape[:2]
    Image.fromarray(np.clip(t / 0.35, 0, 255)[h // 4:h // 4 + 300, w // 4:w // 4 + 400].astype(np.uint8)).save(
        f"out/{name}_E.jpg", quality=92)
    return r
