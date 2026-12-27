from __future__ import annotations

import io
import math
import plistlib
import struct
import wave
from pathlib import Path

import pytest
from fastapi.testclient import TestClient
from PIL import Image

from app.main import create_app


def _make_sample_png(color: tuple[int, int, int] = (210, 110, 50), size: tuple[int, int] = (320, 640)) -> bytes:
    img = Image.new("RGB", size, color)
    buf = io.BytesIO()
    img.save(buf, format="PNG")
    return buf.getvalue()


def _make_sample_wav(duration_sec: float = 35.0, freq: float = 440.0) -> bytes:
    """Create a 35-second WAV (> 30s) to verify strict <= 29.5s ringtone trimming."""
    sr = 22050
    n = int(sr * duration_sec)
    buf = io.BytesIO()
    with wave.open(buf, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        frames = bytearray()
        for i in range(n):
            val = int(12000 * math.sin(2 * math.pi * freq * (i / sr)))
            frames += struct.pack("<h", val)
        wf.writeframes(bytes(frames))
    return buf.getvalue()


@pytest.fixture()
def client(tmp_path: Path) -> TestClient:
    app = create_app(storage_dir=tmp_path / "themes", base_url="http://testserver")
    return TestClient(app)


def test_health_and_catalog(client: TestClient) -> None:
    health = client.get("/health")
    assert health.status_code == 200
    assert health.json()["status"] == "ok"

    catalog = client.get("/api/v1/apps/catalog")
    assert catalog.status_code == 200
    assert len(catalog.json()) >= 16


def test_prompt_only_theme_generation(client: TestClient) -> None:
    resp = client.post(
        "/api/v1/themes",
        json={"prompt": "Rainy 1980s Tokyo jazz cafe, warm neon amber", "sync": True},
    )
    assert resp.status_code == 200
    data = resp.json()
    assert data["status"] == "ready"
    assert data["contains_user_media"] is False
    assert data["is_shareable"] is True
    assert data["slots"]["lock_screen"]["source"] == "ai"
    assert data["slots"]["home_screen"]["source"] == "ai"
    assert data["slots"]["icon_pack"]["source"] == "ai"
    assert data["slots"]["ringtone"]["source"] == "ai"
    assert len(data["slots"]["icon_pack"]["icons"]) == 16
    assert 0 < data["slots"]["ringtone"]["duration_sec"] <= 29.5

    theme_id = data["theme_id"]

    # Verify Lock Screen wallpaper downloads cleanly
    lock_resp = client.get(f"/api/v1/themes/{theme_id}/assets/lock_screen.png")
    assert lock_resp.status_code == 200
    img = Image.open(io.BytesIO(lock_resp.content))
    assert img.size == (1290, 2796)

    # Verify .mobileconfig is valid Apple XML plist with 16 Web Clips & fixed PayloadIdentifier for in-place replacement
    profile_resp = client.get(f"/api/v1/themes/{theme_id}/profile.mobileconfig")
    assert profile_resp.status_code == 200
    assert "application/x-apple-aspen-config" in profile_resp.headers["content-type"]
    plist = plistlib.loads(profile_resp.content)
    assert plist["PayloadType"] == "Configuration"
    assert plist["PayloadIdentifier"] == "com.themestudio.active-icon-pack"
    assert len(plist["PayloadContent"]) == 16
    assert plist["PayloadContent"][0]["PayloadType"] == "com.apple.webClip.managed"
    assert plist["PayloadContent"][0]["PayloadIdentifier"] == "com.themestudio.webclip.com.apple.mobilephone"
    assert len(plist["PayloadContent"][0]["Icon"]) > 100


def test_upload_only_theme_privacy_and_ringtone_trim(client: TestClient) -> None:
    png_bytes = _make_sample_png((30, 60, 140))
    wav_bytes = _make_sample_wav(duration_sec=35.0)  # Intentionally > 30s!

    resp = client.post(
        "/api/v1/themes",
        data={"audio_trim_start": "2.0", "audio_trim_duration": "32.0", "sync": "true"},
        files={
            "lock_screen_file": ("my_photo.png", png_bytes, "image/png"),
            "audio_file": ("my_song.wav", wav_bytes, "audio/wav"),
        },
    )
    assert resp.status_code == 200
    data = resp.json()
    assert data["status"] == "ready"
    assert data["contains_user_media"] is True
    assert data["is_shareable"] is False
    assert data["slots"]["lock_screen"]["source"] == "user_upload"
    assert data["slots"]["home_screen"]["source"] == "derived"
    assert data["slots"]["ringtone"]["source"] == "user_upload"
    # Strictly capped below iOS 26's 30-second ringtone limit
    assert data["slots"]["ringtone"]["duration_sec"] <= 29.5


def test_hybrid_theme_and_slot_swap(client: TestClient) -> None:
    png_bytes = _make_sample_png((200, 90, 60))

    # Hybrid: User uploads Lock Screen photo + provides prompt for matching AI icons & ringtone
    resp = client.post(
        "/api/v1/themes",
        data={"prompt": "Warm desert sunset minimalism", "sync": "true"},
        files={"lock_screen_file": ("sunset.png", png_bytes, "image/png")},
    )
    assert resp.status_code == 200
    data = resp.json()
    assert data["contains_user_media"] is True
    assert data["is_shareable"] is False
    assert data["slots"]["lock_screen"]["source"] == "user_upload"
    assert data["slots"]["home_screen"]["source"] == "derived"
    assert data["slots"]["icon_pack"]["source"] == "ai"
    assert data["slots"]["ringtone"]["source"] == "ai"

    theme_id = data["theme_id"]

    # Regenerate just the ringtone slot
    regen = client.post(
        f"/api/v1/themes/{theme_id}/slots/ringtone/regenerate",
        json={"prompt_override": "Calm acoustic guitar arpeggio"},
    )
    assert regen.status_code == 200
    assert regen.json()["slots"]["ringtone"]["audio_prompt"] == "Calm acoustic guitar arpeggio"
    # Lock Screen remains user_upload and privacy remains locked
    assert regen.json()["slots"]["lock_screen"]["source"] == "user_upload"
    assert regen.json()["is_shareable"] is False

    # Swap icon pack with user texture upload
    tex_bytes = _make_sample_png((20, 25, 35), size=(256, 256))
    swap = client.put(
        f"/api/v1/themes/{theme_id}/slots/icon_pack/upload",
        files={"file": ("texture.png", tex_bytes, "image/png")},
    )
    assert swap.status_code == 200
    assert swap.json()["slots"]["icon_pack"]["source"] == "user_upload"


def test_rejects_empty_request(client: TestClient) -> None:
    resp = client.post("/api/v1/themes", data={"sync": "true"})
    assert resp.status_code == 400


def test_hybrid_credits_byok_and_storekit_redeem(client: TestClient, tmp_path: Path) -> None:
    headers = {"X-User-ID": "user_apple_123"}

    # 1. Starter balance is 3 free managed credits
    q0 = client.get("/api/v1/account/quota", headers=headers)
    assert q0.status_code == 200
    assert q0.json()["credits_remaining"] == 3
    assert q0.json()["byok_configured"] is False

    # 2. Drain starter credits via fast ledger consumption + verify 402 when empty
    ledger = client.app.state.ledger  # type: ignore[attr-defined]
    assert ledger.consume("user_apple_123", amount=3) == (True, 0)

    blocked = client.post(
        "/api/v1/themes",
        headers=headers,
        json={"prompt": "Cyberpunk rain", "sync": True},
    )
    assert blocked.status_code == 402
    assert blocked.json()["detail"]["code"] == "INSUFFICIENT_CREDITS"

    # 3. Upload-only mode stays 100% free even at 0 managed credits
    png_bytes = _make_sample_png((45, 75, 130))
    wav_bytes = _make_sample_wav(duration_sec=5.0)
    free_upload = client.post(
        "/api/v1/themes",
        headers=headers,
        data={"sync": "true"},
        files={
            "lock_screen_file": ("pic.png", png_bytes, "image/png"),
            "audio_file": ("clip.wav", wav_bytes, "audio/wav"),
        },
    )
    assert free_upload.status_code == 200
    assert free_upload.json()["billing_mode"] == "upload_free"
    assert free_upload.json()["is_shareable"] is False

    # 4. BYOK header bypasses managed credits and NEVER persists or leaks the user's API key
    fake_secret = "AIzaSy-TEST-EPHEMERAL-SECRET-KEY-99999"
    byok_headers = {**headers, "X-Gemini-API-Key": fake_secret}
    q_byok = client.get("/api/v1/account/quota", headers=byok_headers)
    assert q_byok.status_code == 200
    assert q_byok.json()["active_mode"] == "byok"
    assert q_byok.json()["byok_configured"] is True

    byok_resp = client.post(
        "/api/v1/themes",
        headers=byok_headers,
        json={"prompt": "Botanical moss cabin", "sync": True},
    )
    assert byok_resp.status_code == 200
    byok_data = byok_resp.json()
    assert byok_data["billing_mode"] == "byok"
    assert fake_secret not in byok_resp.text

    # Confirm the saved manifest.json on disk never contains the BYOK key
    manifest_disk = (tmp_path / "themes" / byok_data["theme_id"] / "manifest.json").read_text(encoding="utf-8")
    assert fake_secret not in manifest_disk

    # 5. StoreKit 2 credit pack redemption is idempotent and unlocks managed mode again
    redeem1 = client.post(
        "/api/v1/account/credits/redeem",
        headers=headers,
        json={"product_id": "com.themestudio.credits.10", "transaction_id": "txn_storekit_001"},
    )
    assert redeem1.status_code == 200
    assert redeem1.json()["credits_added"] == 10
    assert redeem1.json()["credits_remaining"] == 10

    # Replaying same transaction_id adds 0 credits
    redeem_dup = client.post(
        "/api/v1/account/credits/redeem",
        headers=headers,
        json={"product_id": "com.themestudio.credits.10", "transaction_id": "txn_storekit_001"},
    )
    assert redeem_dup.status_code == 200
    assert redeem_dup.json()["credits_added"] == 0
    assert redeem_dup.json()["credits_remaining"] == 10


def test_pwa_routes_and_dynamic_https_urls(tmp_path: Path) -> None:
    # Create app WITHOUT hardcoded base_url so it resolves host dynamically from proxy headers (Cloud Run / Render).
    app = create_app(storage_dir=tmp_path / "pwa_themes", base_url=None)
    client = TestClient(app)

    idx = client.get("/")
    assert idx.status_code == 200
    assert "apple-mobile-web-app-capable" in idx.text

    manifest = client.get("/manifest.webmanifest")
    assert manifest.status_code == 200
    assert manifest.json()["display"] == "standalone"

    sw = client.get("/sw.js")
    assert sw.status_code == 200
    assert "CACHE_NAME" in sw.text

    icon = client.get("/apple-touch-icon.png")
    assert icon.status_code == 200
    assert icon.headers["content-type"] == "image/png"
    assert Image.open(io.BytesIO(icon.content)).size == (512, 512)

    # Verify asset & .mobileconfig URLs match reverse-proxy HTTPS origin
    resp = client.post(
        "/api/v1/themes",
        headers={
            "X-Forwarded-Proto": "https",
            "X-Forwarded-Host": "themestudio.example.app",
            "X-User-ID": "pwa_tester",
        },
        json={"prompt": "Minimalist arctic aurora", "sync": True},
    )
    assert resp.status_code == 200
    body = resp.json()
    assert body["slots"]["lock_screen"]["asset_url"].startswith("https://themestudio.example.app/api/v1/themes/")
    assert body["slots"]["icon_pack"]["profile_url"].startswith("https://themestudio.example.app/api/v1/themes/")
    assert body["slots"]["ringtone"]["ringtone_url"].startswith("https://themestudio.example.app/api/v1/themes/")


def test_regenerate_404_refunds_credit_and_blocks_path_traversal(client: TestClient) -> None:
    headers = {"X-User-ID": "refund_tester"}
    before = client.get("/api/v1/account/quota", headers=headers).json()["credits_remaining"]

    missing = client.post("/api/v1/themes/thm_does_not_exist/slots/ringtone/regenerate", headers=headers)
    assert missing.status_code == 404

    after = client.get("/api/v1/account/quota", headers=headers).json()["credits_remaining"]
    assert after == before

    # Attempt path traversal on asset download
    traversal = client.get("/api/v1/themes/thm_does_not_exist/assets/..%2F_credits.json")
    assert traversal.status_code == 404



