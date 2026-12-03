"""v11.71 item 2: video off in the test phase (env VIDEO_ENABLED default 0)."""
import pytest

import main
from test_v11 import env  # noqa: F401


def test_default_flag_off():
    import os
    assert os.environ.get("VIDEO_ENABLED") in (None, "", "0")
    assert main._flag("VIDEO_ENABLED", "0") is False


@pytest.mark.video_off
def test_video_endpoints_off(env, monkeypatch):  # noqa: F811
    c, _, _, _ = env
    assert main.VIDEO_ENABLED is False
    assert c.get("/v1/video/styles").json() == {"styles": [], "enabled": False}
    assert c.get("/v1/video/options").json()["enabled"] is False
    called = []

    async def submit(*a, **k):
        called.append(1)
        return "rid"

    monkeypatch.setattr(main.VP, "submit", submit)
    r = c.post("/v1/video/generate", data={"device_id": "dev_video_off_1", "prompt": "a cat walks"})
    assert r.status_code == 403
    assert r.json()["detail"]["reason"] == "video_off"
    assert called == []
