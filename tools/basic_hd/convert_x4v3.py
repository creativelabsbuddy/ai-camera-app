"""realesr-general-x4v3 (BSD-3, xinntao/Real-ESRGAN) -> TFLite with the 2x
output built in: SRVGG 4x -> OpenCV INTER_LANCZOS4 2x downsample (fixed
8x8 depthwise stride-2 conv, same taps as cv2.resize for an exact /2).
Input  [1,T,T,3] float32 RGB 0..1   Output [1,2T,2T,3] float32 RGB 0..1.
"""
import math, sys
import numpy as np
import torch
import tensorflow as tf
sys.path.insert(0, '.')
from srvgg_arch import SRVGGNetCompact

T = int(sys.argv[1]) if len(sys.argv) > 1 else 320
OUT = sys.argv[2] if len(sys.argv) > 2 else f'x4v3_2x_t{T}.tflite'

net = SRVGGNetCompact(3, 3, 64, 32, 4, 'prelu')
sd = torch.load('realesr-general-x4v3.pth', map_location='cpu', weights_only=True)
net.load_state_dict(sd['params'] if 'params' in sd else sd['params_ema'], strict=True)
net.eval()

def lanczos4_coeffs(x):
    s45 = 0.70710678118654752440084436210485
    cs = [(1, 0), (-s45, -s45), (0, 1), (s45, -s45), (-1, 0), (s45, s45), (0, -1), (-s45, s45)]
    y0 = -(x + 3) * math.pi * 0.25
    s0, c0 = math.sin(y0), math.cos(y0)
    c = []
    for i in range(8):
        y = -(x + 3 - i) * math.pi * 0.25
        c.append((cs[i][0] * s0 + cs[i][1] * c0) / (y * y))
    s = sum(c)
    return np.array([v / s for v in c], np.float32)

L1 = lanczos4_coeffs(0.5)
K2 = np.outer(L1, L1).astype(np.float32)

convs = [m for m in net.body if isinstance(m, torch.nn.Conv2d)]
acts = [m for m in net.body if isinstance(m, torch.nn.PReLU)]
W = []
for i, cv in enumerate(convs):
    w = cv.weight.detach().numpy(); b = cv.bias.detach().numpy()
    if i == len(convs) - 1:
        # torch PixelShuffle channel c*16 + i*4 + j  ->  TF depth_to_space (i*4+j)*3 + c
        perm = [c * 16 + k for k in range(16) for c in range(3)]
        w = w[perm]; b = b[perm]
    W.append((tf.constant(np.transpose(w, (2, 3, 1, 0)).copy()), tf.constant(b.copy())))
A = [tf.constant(a.weight.detach().numpy().reshape(1, 1, 1, -1).copy()) for a in acts]
NA = [-a for a in A]
KD = tf.constant(np.repeat(K2[:, :, None, None], 3, axis=2).copy())

@tf.function(input_signature=[tf.TensorSpec([1, T, T, 3], tf.float32, name='rgb')])
def serve(inp):
    x = inp
    for i, (w, b) in enumerate(W):
        x = tf.nn.conv2d(x, w, 1, 'SAME') + b
        if i < len(A):
            x = tf.nn.relu(x) + NA[i] * tf.nn.relu(-x)
    y4 = tf.nn.depth_to_space(x, 4) + tf.image.resize(inp, (4 * T, 4 * T), method='nearest')
    y4 = tf.pad(y4, [[0, 0], [3, 3], [3, 3], [0, 0]])
    return {'rgb2x': tf.nn.depthwise_conv2d(y4, KD, [1, 2, 2, 1], 'VALID')}

conv = tf.lite.TFLiteConverter.from_concrete_functions([serve.get_concrete_function()])
tfl = conv.convert()
open(OUT, 'wb').write(tfl)
print('wrote', OUT, len(tfl))

# --- verify against torch + cv2 lanczos (float) on a random-ish tile ---
import cv2
rng = np.random.default_rng(0)
src = cv2.GaussianBlur(rng.random((T, T, 3)).astype(np.float32), (0, 0), 2)
src = (src - src.min()) / (src.max() - src.min())
with torch.no_grad():
    ref4 = net(torch.from_numpy(src.transpose(2, 0, 1)[None])).numpy()[0].transpose(1, 2, 0)
ref2 = cv2.resize(ref4, (2 * T, 2 * T), interpolation=cv2.INTER_LANCZOS4)
it = tf.lite.Interpreter(model_content=tfl)
it.allocate_tensors()
it.set_tensor(it.get_input_details()[0]['index'], src[None])
it.invoke()
got = it.get_tensor(it.get_output_details()[0]['index'])[0]
m = 8
d = np.abs(got[m:-m, m:-m] - ref2[m:-m, m:-m])
print('max abs diff interior', float(d.max()), 'mean', float(d.mean()))
print('ops', sorted({o['op_name'] for o in it._get_ops_details()}))
