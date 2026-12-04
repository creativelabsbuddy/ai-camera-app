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
    assert _acct(c, dev)["free_daily"] == 1  # charged when the result was produced
    _gone(monkeypatch, False)
    g = c.get("/v1/enhance/result/req_abcdef12", params={"device_id": dev})
    assert g.status_code == 200
    assert g.headers["X-Recovered"] == "1"
    assert g.headers["X-Credits-Charged"] == "1"
    assert g.content[:4] == b"\x89PNG"
    assert _acct(c, dev)["free_daily"] == 1  # fetch is free (already charged)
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
    assert _acct(c, dev)["free_daily"] == 2  # cancelled before the provider: free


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
    assert _acct(c, dev)["free_daily"] == 1  # charged on produce, before the retry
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


# -- v11.71 cancel policy: nothing free once provider cost is incurred ------
def _cancel(c, dev, rid):
    return c.post("/v1/enhance/cancel", data={"device_id": dev, "request_id": rid}).json()


def test_cancel_flag_default_on():
    assert main.CANCEL_CHARGES is True


def test_cancel_before_provider_is_free_and_provider_never_called(env):  # noqa: F811
    c, _, _, up = env
    dev = "dev_cc_1"
    assert _cancel(c, dev, "req_early001")["ok"]
    r = enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_early001")
    assert r.status_code == 499
    assert up.calls == []  # the provider was never called
    assert _acct(c, dev)["free_daily"] == 2


def test_cancel_during_provider_call_still_charges(env, monkeypatch):  # noqa: F811
    c, _, _, up = env
    dev = "dev_cc_2"
    up.reply = enc(scene(600, 800), "PNG")
    inner = main.call_openrouter

    async def cancel_mid_call(payload):
        out = await inner(payload)  # provider cost incurred ...
        res = await main.enhance_cancel(device_id=dev, request_id="req_mid00001")
        assert res["ok"] and res["charged"] == "when_produced"  # ... then Cancel arrives
        return out

    monkeypatch.setattr(main, "call_openrouter", cancel_mid_call)
    _gone(monkeypatch)  # the app closed its socket on Cancel
    r = enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_mid00001")
    assert len(up.calls) == 1
    assert _acct(c, dev)["free_daily"] == 1  # charged once
    # the kept result is already paid: fetching it is free
    _gone(monkeypatch, False)
    g = c.get("/v1/enhance/result/req_mid00001", params={"device_id": dev})
    assert g.status_code == 200 and g.content[:4] == b"\x89PNG"
    assert _acct(c, dev)["free_daily"] == 1
    assert r.status_code in (200, 499)


def test_cancel_after_result_kept_charges_once(env, monkeypatch):  # noqa: F811
    c, _, _, up = env
    dev = "dev_cc_3"
    up.reply = enc(scene(600, 800), "PNG")
    _gone(monkeypatch)
    assert enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_kept0001").status_code == 499
    assert _acct(c, dev)["free_daily"] == 1  # already charged when produced
    res = _cancel(c, dev, "req_kept0001")
    assert res.get("charged") is True  # already paid; result kept
    assert _acct(c, dev)["free_daily"] == 1
    _cancel(c, dev, "req_kept0001")  # again: no second charge
    assert _acct(c, dev)["free_daily"] == 1
    _gone(monkeypatch, False)
    g = c.get("/v1/enhance/result/req_kept0001", params={"device_id": dev})
    assert g.status_code == 200 and g.content[:4] == b"\x89PNG"
    assert _acct(c, dev)["free_daily"] == 1


def test_cancel_with_failed_provider_stays_free(env, monkeypatch):  # noqa: F811
    c, _, _, up = env
    dev = "dev_cc_4"
    up.mode = "fail"
    inner = main.call_openrouter

    async def cancel_mid_call(payload):
        out = await inner(payload)
        await main.enhance_cancel(device_id=dev, request_id="req_fail0001")
        return out

    monkeypatch.setattr(main, "call_openrouter", cancel_mid_call)
    r = enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_fail0001")
    assert r.status_code >= 500
    assert _acct(c, dev)["free_daily"] == 2  # failed call: free


def test_cancel_flag_off_old_behaviour(env, monkeypatch):  # noqa: F811
    c, _, _, up = env
    dev = "dev_cc_5"
    up.reply = enc(scene(600, 800), "PNG")
    monkeypatch.setattr(main, "CANCEL_CHARGES", False)
    monkeypatch.setattr(main, "CHARGE_ON_PRODUCE", False)
    _gone(monkeypatch)
    enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_off00001")
    assert _acct(c, dev)["free_daily"] == 2  # stashed, not charged yet
    _cancel(c, dev, "req_off00001")
    assert c.get("/v1/enhance/result/req_off00001", params={"device_id": dev}).status_code == 404
    assert _acct(c, dev)["free_daily"] == 2


def test_charge_on_produce_flag_default_on():
    assert main.CHARGE_ON_PRODUCE is True


def test_charge_on_produce_off_charges_on_fetch(env, monkeypatch):  # noqa: F811
    c, _, _, up = env
    dev = "dev_cop_off"
    up.reply = enc(scene(600, 800), "PNG")
    monkeypatch.setattr(main, "CHARGE_ON_PRODUCE", False)
    _gone(monkeypatch)
    assert enhance(c, enc(scene(600, 800)), dev=dev, request_id="req_copoff01").status_code == 499
    assert _acct(c, dev)["free_daily"] == 2  # not charged yet
    _gone(monkeypatch, False)
    g = c.get("/v1/enhance/result/req_copoff01", params={"device_id": dev})
    assert g.status_code == 200 and g.headers["X-Credits-Charged"] == "1"
    assert _acct(c, dev)["free_daily"] == 1
    g2 = c.get("/v1/enhance/result/req_copoff01", params={"device_id": dev})
    assert g2.status_code == 200 and g2.content == g.content
    assert _acct(c, dev)["free_daily"] == 1
