"""Reference steps 1-3 of set12 (Python/OpenCV) for set11_1_dimroom.jpg.
Writes the upright RGBA input, the 1280 proxy RGBA and the reference
RGBA output (raw) so the Dart port can be compared on identical pixels."""
import json, sys
from pathlib import Path
import numpy as np
from PIL import Image, ImageOps
sys.path.insert(0, '/workspace/basichd-build')
from run_set7_flower_tone_x4v3 import PROXY_LONG, STATS_STEP, apply_tone_rgb, auto_tone_for, downscale_long, tone_stats_of
from run_set12_denoise_boost_x4v3 import ycc_bilateral, boost

SRC = Path('/workspace/ai-camera-app/ondevice_test/set11/set11_1_dimroom.jpg')
OUT = Path('/workspace/basichd-build/parity')
im = ImageOps.exif_transpose(Image.open(SRC)).convert('RGB')
w, h = im.size
proxy = downscale_long(im, PROXY_LONG)
pa = np.array(proxy, dtype=np.uint8)
a = np.array(im, dtype=np.uint8)
def rgba(x):
    return np.dstack([x, np.full(x.shape[:2], 255, np.uint8)]).tobytes()
(OUT / 'in.rgba').write_bytes(rgba(a))
(OUT / 'proxy.rgba').write_bytes(rgba(pa))
params = auto_tone_for(tone_stats_of(pa, step=STATS_STEP))
toned = apply_tone_rgb(a, params, mono=False)
den = ycc_bilateral(toned)
(OUT / 'ref_denoise.rgba').write_bytes(rgba(den))
b, cs = boost(den)
(OUT / 'ref_out.rgba').write_bytes(rgba(b))
(OUT / 'meta.json').write_text(json.dumps({'w': w, 'h': h, 'pw': pa.shape[1], 'ph': pa.shape[0], 'tone': params, 'clarity_sigma': cs}))
print(w, h, pa.shape, params)
