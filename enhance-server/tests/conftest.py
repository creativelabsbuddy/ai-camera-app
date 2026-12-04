import os
import sys

import pytest

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


@pytest.fixture(autouse=True)
def _isolated_v11_stores(tmp_path):
    """Every test gets fresh prompt / pose stores in tmp (never ./*.sqlite3)."""
    import main
    main.reset_mode_prompts(str(tmp_path / "mode_prompts.sqlite3"))
    main.reset_poses(str(tmp_path / "poses_auto.sqlite3"), str(tmp_path / "media" / "poses_auto"), seed=False)
    yield


@pytest.fixture(autouse=True)
def _no_signup_bonus(request, monkeypatch):
    """v11.71 gives a new device 3 signup credits. Most older tests count
    credits from the 2 free daily ones, so they run without the bonus;
    tests marked `signup_bonus` (and test_v1171_credits) keep it."""
    import ledger as L
    if request.node.get_closest_marker("signup_bonus") is None and \
            "test_v1171_credits" not in request.node.nodeid:
        monkeypatch.setattr(L, "SIGNUP_CREDITS", 0)
    yield


@pytest.fixture(autouse=True)
def _legacy_test_packs(request, monkeypatch):
    """v11.71 removed pack_25/pack_60/pack_140/shot_1 from the real catalogue
    (final: pro_monthly, pro_plus_monthly, pack_12). Older tests use those
    ids only as a convenient way to fund a device, so they are re-added for
    TESTS ONLY. test_v1171_credits runs against the real catalogue."""
    import ledger as L
    if "test_v1171_credits" not in request.node.nodeid:
        monkeypatch.setitem(L.PRODUCTS, "pack_25", {"title": "t25", "price_inr": 49, "credits": 25, "kind": "pack"})
        monkeypatch.setitem(L.PRODUCTS, "pack_60", {"title": "t60", "price_inr": 99, "credits": 60, "kind": "pack"})
        monkeypatch.setitem(L.PRODUCTS, "pack_140", {"title": "t140", "price_inr": 199, "credits": 140, "kind": "pack"})
        monkeypatch.setitem(L.PRODUCTS, "pro_monthly",
                            {"title": "Pro", "price_inr": 99, "credits": 100, "kind": "subscription"})
    yield


@pytest.fixture(autouse=True)
def _no_network(monkeypatch):
    """Tests never reach OpenRouter (or any network): no key, and every
    real httpx request raises."""
    import httpx
    import main

    def _blocked(*a, **k):
        raise RuntimeError("network blocked in tests")

    monkeypatch.setattr(main, "_api_key", lambda: _blocked(), raising=False)
    monkeypatch.setattr(httpx.AsyncHTTPTransport, "handle_async_request", _blocked)
    monkeypatch.setattr(httpx.HTTPTransport, "handle_request", _blocked)
    yield


@pytest.fixture
def legacy_tiers(monkeypatch):
    """v11.70: run a test on the v11.69 tiers (SINGLE_TIER=0 undo path):
    HD / Full HD / Ultra HD credits, Real-ESRGAN upscale, no tier line."""
    import ledger as L
    import main
    monkeypatch.setattr(L, "SINGLE_TIER", False)
    monkeypatch.setattr(main, "UPSCALE_TIERS", {"full_hd": 1920, "ultra_hd": 2560})
    yield


@pytest.fixture(autouse=True)
def _video_on_for_older_tests(request, monkeypatch):
    """v11.71: video is OFF by default (env VIDEO_ENABLED). Older video tests
    run with it on; tests marked ``video_off`` keep the default."""
    import main
    if request.node.get_closest_marker("video_off") is None:
        monkeypatch.setattr(main, "VIDEO_ENABLED", True)
    yield


def pytest_configure(config):
    config.addinivalue_line("markers", "video_off: keep v11.71 VIDEO_ENABLED off")
