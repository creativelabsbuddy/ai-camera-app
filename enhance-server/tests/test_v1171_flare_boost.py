"""v11.71 item 11: approved boosted-colour prompt on the Flare Pro Photo
path only. Mocked upstream — no paid calls."""
import main
import prompts as P
from test_v11 import enc, env, scene, enhance  # noqa: F401

APPROVED = (
    "Restore this photo: remove blur, noise, pixelation and compression artifacts, "
    "and recover natural fine detail with realistic textures. "
    "Keep the exact same scene, framing, people, objects and identity; "
    "do not add, remove or redesign anything, and do not invent facial details. "
    "Boost the colours: make them richer, more vibrant and post-ready, with pleasing contrast. "
    "Where details are irrecoverable, preserve natural softness rather than inventing information. "
    "Target a very detailed Ultra HD result with crisp fine texture."
)


def test_flare_photo_prompt_is_exactly_the_approved_one(env):  # noqa: F811
    c, _, _, up = env
    r = enhance(c, enc(scene(600, 800)), dev="dev_fb_1", photo_look="studio")
    assert r.status_code == 200, r.text
    assert up.calls[-1]["model"] == main.MODEL
    assert up.calls[-1]["prompt"] == APPROVED


def test_sunburst_night_portrait_unchanged():
    assert not main.flare_boost_on(main.SUNBURST_MODEL, "photo", False, False, False)
    assert not main.flare_boost_on(main.MODEL, "night", False, False, False)
    assert not main.flare_boost_on(main.MODEL, "portrait", False, False, False)
    assert not main.flare_boost_on(main.MODEL, "macro", False, False, False)
    assert not main.flare_boost_on(main.MODEL, "photo", True, False, False)
    assert not main.flare_boost_on(main.MODEL, "photo", False, True, False)
    assert not main.flare_boost_on(main.MODEL, "photo", False, False, True)
    assert main.flare_boost_on(main.MODEL, "photo", False, False, False)


def test_natural_look_keeps_restore_prompt(env):  # noqa: F811
    c, _, _, up = env
    r = enhance(c, enc(scene(600, 800)), dev="dev_fb_2", photo_look="natural")
    assert r.status_code == 200, r.text
    assert up.calls[-1]["model"] == main.SUNBURST_MODEL
    assert up.calls[-1]["prompt"].startswith(P.UNIVERSAL_ENHANCE_PROMPT)
    assert "Boost the colours" not in up.calls[-1]["prompt"]


def test_night_keeps_restore_prompt(env):  # noqa: F811
    c, _, _, up = env
    r = enhance(c, enc(scene(600, 800)), dev="dev_fb_3", mode="night")
    if r.status_code == 200:
        assert "Boost the colours" not in up.calls[-1]["prompt"]


def test_flag_off_restores_old_prompt(env, monkeypatch):  # noqa: F811
    c, _, _, up = env
    monkeypatch.setattr(main, "FLARE_COLOR_BOOST", False)
    r = enhance(c, enc(scene(600, 800)), dev="dev_fb_4")
    assert r.status_code == 200, r.text
    assert up.calls[-1]["prompt"].startswith(P.UNIVERSAL_ENHANCE_PROMPT)


def test_app_prompt_parity():
    import os
    src = open(os.path.join(os.path.dirname(__file__), "..", "..", "ai_camera", "lib",
                            "services", "prompt_builder.dart")).read()
    assert f"'{P.FLARE_BOOST_PROMPT}'" in src
