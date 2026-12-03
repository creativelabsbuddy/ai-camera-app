"""v11.71 item 9: refund policy + result recovery after a network drop.
Mocked — no real API calls."""
import pytest
from fastapi import Request

import main
from test_v11 import enc, env, scene, enhance  # noqa: F401


def _acct(c, dev):
    return c.get("/v1/account", params={"device_id": dev}).json()["state"]


@pytest.fixture(autouse=True)
def _clean():
    main._recovery.clear()
    yield
    main._recovery.clear()


def _gone(monkeypatch, on=True):
    async def gone(self):
        return on
    monkeypatch.setattr(Request, "is_disconnected", gone)


def test_flag_default_on():
    assert main.RESULT_RECOVERY is True


def test_network_drop_result_recovered_and_charged_once(env, monkeypatch):  # noqa: F811
    c, _, _, up = env
    dev = "dev_rec_1"
    up.reply = enc(scene(600, 800), "PNG")
    _gone(monkeypatch)
    r = enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_abcdef12")
    assert r.status_code == 499
    assert _acct(c, dev)["free_daily"] == 2  # not charged yet
    _gone(monkeypatch, False)
    g = c.get("/v1/enhance/result/req_abcdef12", params={"device_id": dev})
    assert g.status_code == 200
    assert g.headers["X-Recovered"] == "1"
    assert g.headers["X-Credits-Charged"] == "1"
    assert g.content[:4] == b"\x89PNG"
    assert _acct(c, dev)["free_daily"] == 1  # charged on delivery
    # fetching again is free (same result, no second charge)
    g2 = c.get("/v1/enhance/result/req_abcdef12", params={"device_id": dev})
    assert g2.status_code == 200 and g2.content == g.content
    assert _acct(c, dev)["free_daily"] == 1
    # another device cannot read it
    assert c.get("/v1/enhance/result/req_abcdef12", params={"device_id": "dev_rec_x"}).status_code == 404


def test_cancel_drops_result_no_charge(env, monkeypatch):  # noqa: F811
    c, _, _, up = env
    dev = "dev_rec_2"
    up.reply = enc(scene(600, 800), "PNG")
    assert c.post("/v1/enhance/cancel", data={"device_id": dev, "request_id": "req_cancel01"}).json()["ok"]
    r = enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_cancel01")
    assert r.status_code == 499
    assert up.calls == []  # cancelled before the AI ran
    _gone(monkeypatch)
    r = enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_cancel02")
    assert r.status_code == 499
    c.post("/v1/enhance/cancel", data={"device_id": dev, "request_id": "req_cancel02"})
    assert c.get("/v1/enhance/result/req_cancel02", params={"device_id": dev}).status_code == 404
    assert _acct(c, dev)["free_daily"] == 2


def test_delivered_result_refetch_free(env):  # noqa: F811
    c, _, _, up = env
    dev = "dev_rec_3"
    up.reply = enc(scene(600, 800), "PNG")
    r = enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_deliv001")
    assert r.status_code == 200 and r.headers["X-Credits-Charged"] == "1"
    g = c.get("/v1/enhance/result/req_deliv001", params={"device_id": dev})
    assert g.status_code == 200 and g.content == r.content
    assert _acct(c, dev)["free_daily"] == 1  # charged once only


def test_failed_call_not_kept_not_charged(env):  # noqa: F811
    c, _, _, up = env
    dev = "dev_rec_4"
    up.mode = "fail"
    r = enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_fail0001")
    assert r.status_code >= 400
    assert c.get("/v1/enhance/result/req_fail0001", params={"device_id": dev}).status_code == 404
    assert _acct(c, dev)["free_daily"] == 2


def test_no_request_id_old_behaviour(env, monkeypatch):  # noqa: F811
    c, _, _, up = env
    dev = "dev_rec_5"
    up.reply = enc(scene(600, 800), "PNG")
    _gone(monkeypatch)
    r = enhance(c, enc(scene(600, 800)), dev=dev)
    assert r.status_code == 499
    assert main._recovery == {}
    assert _acct(c, dev)["free_daily"] == 2


def test_resend_same_id_serves_kept_result(env, monkeypatch):  # noqa: F811
    c, _, _, up = env
    dev = "dev_rec_6"
    up.reply = enc(scene(600, 800), "PNG")
    _gone(monkeypatch)
    assert enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_resend01").status_code == 499
    n = len(up.calls)
    _gone(monkeypatch, False)
    r = enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_resend01")
    assert r.status_code == 200 and r.headers["X-Recovered"] == "1"
    assert len(up.calls) == n  # no second AI call
    r2 = enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_resend01")
    assert r2.status_code == 200 and len(up.calls) == n
    assert _acct(c, dev)["free_daily"] == 1  # charged once


def test_pending_poll_202():
    from fastapi.testclient import TestClient
    c = TestClient(main.app)
    # device id must pass _check_device; use the stored key format
    dev = "dev_rec_7"
    main._recovery[f"{dev}:req_pend0001"] = {"state": "pending", "t": main.time.monotonic()}
    assert c.get("/v1/enhance/result/req_pend0001", params={"device_id": dev}).status_code == 202
