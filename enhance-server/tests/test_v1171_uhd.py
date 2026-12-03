"""v11.71 item 1: Ultra HD (UHD) tier — fal SeedVR2 2x after the enhance
result, behind env UHD_TIER (default off). Mocked — no real API calls."""
import io

from PIL import Image

import ledger as L
import main
from test_v11 import enc, env, scene, enhance  # noqa: F401


def _buy(c, dev):
    r = c.post("/v1/purchase", json={"device_id": dev, "product_id": "pack_25"})
    assert r.status_code == 200, r.text


def test_uhd_off_by_default_and_payload():
    assert main.UHD_TIER is False
    pl = main.seedvr_payload("data:x")
    assert pl == {"image_url": "data:x", "upscale_mode": "factor", "upscale_factor": 2,
                  "noise_scale": 0.1, "output_format": "png"}
    assert main.UHD_FACTOR == 2
    assert not main.uhd_requested("ultra_hd", "photo")


def test_uhd_off_ultra_hd_is_plain_hd(env, monkeypatch):  # noqa: F811
    c, _, _, up = env
    called = []

    async def sv(img):
        called.append(1)
        return img, 0.0

    monkeypatch.setattr(main, "seedvr_upscale", sv)
    dev = "dev_uhd_off"
    _buy(c, dev)
    up.reply = enc(scene(600, 800), "PNG")
    r = enhance(c, enc(scene(600, 800)), dev=dev, quality="ultra_hd")
    assert r.status_code == 200, r.text
    assert r.headers["X-Credits-Charged"] == "1"
    assert called == []


def test_uhd_on_flare_low_then_seedvr_existing_tier_credits(env, monkeypatch):  # noqa: F811
    c, _, _, up = env
    monkeypatch.setattr(main, "UHD_TIER", True)
    seen = []

    async def sv(img):
        im = Image.open(io.BytesIO(img))
        seen.append(im.size)
        big = im.resize((im.width * 2, im.height * 2))
        b = io.BytesIO()
        big.save(b, "PNG")
        return b.getvalue(), 0.002

    monkeypatch.setattr(main, "seedvr_upscale", sv)
    dev = "dev_uhd_on"
    _buy(c, dev)
    # use the one-time premium trial first so credits are exercised
    c.post("/v1/purchase", json={"device_id": dev, "product_id": "pack_25"})
    up.reply = enc(scene(600, 800), "PNG")
    r = enhance(c, enc(scene(600, 800)), dev=dev, quality="ultra_hd")
    assert r.status_code == 200, r.text
    assert seen == [(600, 800)]
    pl = up.calls[-1]
    assert pl["quality"] == "low" and pl["resolution"] == "1K"
    assert r.headers["X-Upscale"] == "seedvr"
    assert Image.open(io.BytesIO(r.content)).size == (1200, 1600)
    # charged by the existing ledger ultra_hd tier (trial or its credits)
    used = r.headers.get("X-Trials-Used", "")
    assert used == "uhd_4k" or r.headers["X-Credits-Charged"] == str(L.TIERS["ultra_hd"][1])


def test_uhd_seedvr_failure_delivers_hd_and_charges_hd(env, monkeypatch):  # noqa: F811
    c, _, _, up = env
    monkeypatch.setattr(main, "UHD_TIER", True)

    async def boom(img):
        raise RuntimeError("fal down")

    monkeypatch.setattr(main, "seedvr_upscale", boom)
    dev = "dev_uhd_fail"
    _buy(c, dev)
    up.reply = enc(scene(600, 800), "PNG")
    r = enhance(c, enc(scene(600, 800)), dev=dev, quality="ultra_hd")
    assert r.status_code == 200, r.text
    assert r.headers["X-Upscale"] == "seedvr_failed"
    assert r.headers["X-Credits-Charged"] == "1"
    assert r.headers.get("X-Trials-Used", "") == ""
    assert Image.open(io.BytesIO(r.content)).size == (600, 800)


def test_uhd_never_for_macro(monkeypatch):
    monkeypatch.setattr(main, "UHD_TIER", True)
    assert main.uhd_requested("ultra_hd", "photo")
    assert main.uhd_requested("4k", "portrait")
    assert not main.uhd_requested("ultra_hd", "macro")
    assert not main.uhd_requested("hd", "photo")
