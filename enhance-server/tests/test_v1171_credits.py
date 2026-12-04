"""v11.71 FINAL credits (Ankush): HD 1, library style 1, custom prompt 2,
Full HD 2, Ultra HD 3 (no 4K). Free: 3 credits once at signup + 2 free HD a
day. Products: Pro ₹99 = 30, Pro Plus ₹199 = 60, top-up ₹49 = 12.
This module runs against the REAL catalogue (see conftest)."""
import datetime as dt
import io

import pytest
from PIL import Image

from fastapi.testclient import TestClient

import ledger as L
import main
import styles as S
from test_server import T0 as _T0, Upstream, account, enhance, jpeg

T0 = dt.datetime(2026, 12, 5, 10, 0, tzinfo=L.IST)


def test_tier_costs_and_no_4k():
    assert [(k, v[1]) for k, v in L.TIERS.items()] == [("hd", 1), ("full_hd", 2), ("ultra_hd", 3)]
    assert "4k" not in L.TIERS and L.PREMIUM_TIERS == {"ultra_hd"}
    assert L.LIBRARY_STYLE_CREDITS == 1 and L.CUSTOM_PROMPT_CREDITS == 2
    assert L.LEGACY_QUALITY == {"4k": "ultra_hd"}


def test_final_catalogue_only():
    assert set(L.PRODUCTS) == {"pro_monthly", "pro_plus_monthly", "pack_12"}
    pm, pp, pk = (L.PRODUCTS[k] for k in ("pro_monthly", "pro_plus_monthly", "pack_12"))
    assert (pm["price_inr"], pm["credits"], pm["kind"]) == (99, 30, "subscription")
    assert (pp["price_inr"], pp["credits"], pp["kind"]) == (199, 60, "subscription")
    assert (pk["price_inr"], pk["credits"], pk["kind"]) == (49, 12, "pack")
    for gone in ("pack_25", "pack_60", "pack_140", "shot_1"):
        assert gone not in L.PRODUCTS


def test_signup_three_once_plus_two_daily():
    s = L.State.initial(T0)
    assert s.free_daily == 2 and s.pack_credits == 3 and L.FREE_DAILY == 2 and L.SIGNUP_CREDITS == 3
    # The 3 are granted once: a new IST day refreshes the daily 2, not the 3.
    s = L.refresh(L.State(free_daily=0, free_daily_date=L.ist_date(T0), pack_credits=3), T0 + dt.timedelta(days=1))
    assert s.free_daily == 2 and s.pack_credits == 3


def test_purchase_mirrors_products():
    now = T0
    s = L.apply_purchase(L.State.initial(now), "pack_12", now)
    assert s.pack_credits == 3 + 12
    s = L.apply_purchase(L.State.initial(now), "pro_plus_monthly", now)
    assert s.sub_credits == 60 and s.pro_until is not None
    s = L.apply_purchase(L.State.initial(now), "pro_monthly", now)
    assert s.sub_credits == 30
    with pytest.raises(Exception):
        L.apply_purchase(L.State.initial(now), "shot_1", now)


def test_style_effective_cost_fixed_one(monkeypatch):
    st = S.Style(id="a", name="A", category="Travel", prompt="p", credit_cost=5)
    assert st.effective_credit_cost == 1 and st.public_json()["credit_cost"] == 1
    assert st.admin_json()["credit_cost"] == 5 and st.admin_json()["effective_credit_cost"] == 1
    free = S.Style(id="b", name="B", category="Travel", prompt="p", credit_cost=0)
    assert free.effective_credit_cost == 0  # free stays free
    monkeypatch.setenv("STYLE_CREDITS_FIXED", "0")
    assert st.effective_credit_cost == 5


def test_seed_styles_are_one_credit():
    import json
    import os
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    for p in (os.path.join(here, "seed_styles.json"),
              os.path.join(os.path.dirname(here), "ai_camera", "assets", "styles", "seed_styles.json")):
        data = json.load(open(p, encoding="utf-8"))
        assert {x["credit_cost"] for x in data["styles"]} == {1}, p


def test_enhance_tier_maps_old_4k():
    assert L.enhance_tier("4k", "photo", single=False) == "ultra_hd"


# -- over HTTP ----------------------------------------------------------------
@pytest.fixture()
def env(tmp_path, monkeypatch):
    main.reset_ledger(str(tmp_path / "ledger.sqlite3"))
    store = main.reset_styles(str(tmp_path / "styles.sqlite3"), str(tmp_path / "media" / "styles"))
    monkeypatch.setattr(main, "now_utc", lambda: _T0)
    up = Upstream()
    monkeypatch.setattr(main, "call_openrouter", up)
    monkeypatch.setenv("ALLOW_TEST_PURCHASES", "1")
    return TestClient(main.app), store, up


def _apply(c, dev, **data):
    data = {"device_id": dev, "variations": "1", **data}
    return c.post("/v1/looks/apply", data=data, files={"image": ("me.jpg", jpeg(), "image/jpeg")})


def test_http_products_and_tiers(env):
    c, _, _ = env
    p = c.get("/v1/products").json()
    assert {x["id"]: (x["price_inr"], x["credits"]) for x in p["products"]} == {
        "pro_monthly": (99, 30), "pro_plus_monthly": (199, 60), "pack_12": (49, 12)}
    assert [(t["id"], t["credits"]) for t in p["tiers"]] == [("hd", 1), ("full_hd", 2), ("ultra_hd", 3)]
    assert c.post("/v1/purchase", json={"device_id": "dev_shot_test", "product_id": "shot_1"}).status_code in (400, 404)


def test_http_new_device_gets_3_signup_plus_2_daily(env):
    c, _, _ = env
    a = account(c, "dev_signup_test")
    assert a["state"]["free_daily"] == 2 and a["state"]["pack_credits"] == 3 and a["total"] == 5


def test_http_custom_two_and_library_style_one(env):
    c, store, up = env
    r = _apply(c, "dev_cc_test", custom_prompt="make my shirt red", quality="hd")
    assert r.status_code == 200 and r.json()["credits_charged"] == 2
    st = store.get("silk_saree")
    st.credit_cost = 5  # admin value ignored → fixed 1 credit
    store.upsert(st)
    r = _apply(c, "dev_cc_test", style_id="silk_saree")
    assert r.status_code == 200 and r.json()["credits_charged"] == 1
    assert c.get("/v1/account", params={"device_id": "dev_cc_test"}).json()["total"] == 5 - 2 - 1
    # Old app sending quality "4k" for a custom prompt is mapped to Ultra HD, still 2 credits.
    r = _apply(c, "dev_cc_test", custom_prompt="x", quality="4k")
    assert r.status_code == 200 and r.json()["credits_charged"] == 2


@pytest.mark.usefixtures("legacy_tiers")  # SINGLE_TIER=0 → Ultra HD is its own tier
def test_http_ultra_hd_enhance_costs_three(env):
    c, _, _ = env
    c.post("/v1/purchase", json={"device_id": "dev_ultra_test", "product_id": "pack_12"})
    # A new device has the one-time Ultra HD trial; burn it, then it costs 3.
    r1 = enhance(c, dev="dev_ultra_test", quality="ultra_hd")
    assert r1.status_code == 200
    r2 = enhance(c, dev="dev_ultra_test", quality="ultra_hd")
    assert r2.status_code == 200
    charged = [r.headers["x-credits-charged"] for r in (r1, r2)]
    assert "3" in charged
