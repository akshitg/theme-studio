from __future__ import annotations

import io
import plistlib
from pathlib import Path

import pytest
from PIL import Image

from app.models import (
    AppIconEntry,
    IconPackSlot,
    Palette,
    RingtoneSlot,
    SlotSource,
    ThemeManifest,
    ThemeSlots,
    WallpaperSlot,
    WidgetStyle,
)
from app.services.credits import CreditLedger, STARTER_FREE_CREDITS, verify_gemini_api_key
from app.services.mobileconfig import (
    ACTIVE_PROFILE_IDENTIFIER,
    ACTIVE_PROFILE_UUID,
    build_mobileconfig_profile,
)
from app.services.wallpapers import (
    derive_home_screen_wallpaper,
    estimate_clock_contrast,
    extract_palette_from_image,
    process_uploaded_wallpaper,
)


def _png_bytes(color: tuple[int, int, int], size: tuple[int, int] = (400, 300)) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", size, color).save(buf, format="PNG")
    return buf.getvalue()


def test_extract_palette_dark_and_light() -> None:
    dark_palette = extract_palette_from_image(_png_bytes((15, 22, 40)))
    assert dark_palette.widget_style == WidgetStyle.GLASS_DARK
    assert dark_palette.text_on_surface == "#F8FAFC"
    assert dark_palette.primary.startswith("#") and len(dark_palette.primary) == 7

    light_palette = extract_palette_from_image(_png_bytes((240, 236, 228)))
    assert light_palette.widget_style == WidgetStyle.GLASS_LIGHT
    assert light_palette.text_on_surface == "#111827"


def test_clock_contrast_and_wallpaper_processing(tmp_path: Path) -> None:
    dark_lock = tmp_path / "dark_lock.png"
    dark_contrast = process_uploaded_wallpaper(_png_bytes((12, 16, 28), (600, 400)), dark_lock, 1290, 2796)
    assert dark_contrast == "light"
    assert Image.open(dark_lock).size == (1290, 2796)

    bright_lock = tmp_path / "bright_lock.png"
    bright_contrast = process_uploaded_wallpaper(_png_bytes((245, 245, 240), (600, 400)), bright_lock, 1290, 2796)
    assert bright_contrast == "dark"
    assert estimate_clock_contrast(Image.open(bright_lock)) == "dark"

    home_out = tmp_path / "home.png"
    palette = Palette(
        primary="#D97736",
        accent="#38BDF8",
        surface="#111524",
        text_on_surface="#F8FAFC",
        widget_style=WidgetStyle.GLASS_DARK,
    )
    derive_home_screen_wallpaper(dark_lock, home_out, palette)
    assert home_out.is_file()
    assert Image.open(home_out).size == (1290, 2796)


def test_mobileconfig_in_place_replacement_across_themes(tmp_path: Path) -> None:
    def _build_theme(theme_id: str, title: str, icon_color: tuple[int, int, int]) -> bytes:
        tdir = tmp_path / theme_id
        tdir.mkdir(parents=True, exist_ok=True)
        (tdir / "phone.png").write_bytes(_png_bytes(icon_color, (128, 128)))
        manifest = ThemeManifest(
            theme_id=theme_id,
            title=title,
            palette=Palette(
                primary="#E87A3E",
                accent="#38BDF8",
                surface="#111524",
                text_on_surface="#F8FAFC",
            ),
            slots=ThemeSlots(
                lock_screen=WallpaperSlot(source=SlotSource.AI),
                home_screen=WallpaperSlot(source=SlotSource.AI),
                icon_pack=IconPackSlot(
                    source=SlotSource.AI,
                    icons=[
                        AppIconEntry(
                            app_id="com.apple.mobilephone",
                            display_name="Phone",
                            url_scheme="tel://",
                            glyph_hint="phone",
                            filename="phone.png",
                        )
                    ],
                ),
                ringtone=RingtoneSlot(source=SlotSource.AI),
            ),
        )
        return build_mobileconfig_profile(manifest, tdir)

    p1 = plistlib.loads(_build_theme("thm_alpha", "Tokyo Jazz", (200, 80, 40)))
    p2 = plistlib.loads(_build_theme("thm_beta", "Arctic Dawn", (40, 140, 220)))

    # Same profile & Web Clip identifiers/UUIDs guarantee iOS replaces icons in place.
    assert p1["PayloadIdentifier"] == ACTIVE_PROFILE_IDENTIFIER == p2["PayloadIdentifier"]
    assert p1["PayloadUUID"] == ACTIVE_PROFILE_UUID == p2["PayloadUUID"]
    assert p1["PayloadContent"][0]["PayloadIdentifier"] == p2["PayloadContent"][0]["PayloadIdentifier"]
    assert p1["PayloadContent"][0]["PayloadUUID"] == p2["PayloadContent"][0]["PayloadUUID"]

    # Display name and icon image payload update to the new theme.
    assert p1["PayloadDisplayName"] != p2["PayloadDisplayName"]
    assert p1["PayloadContent"][0]["Icon"] != p2["PayloadContent"][0]["Icon"]


def test_credit_ledger_consume_refund_and_idempotent_redeem(tmp_path: Path) -> None:
    ledger = CreditLedger(tmp_path / "credits.json")
    assert ledger.get_balance("u1") == STARTER_FREE_CREDITS

    ok, rem = ledger.consume("u1", 2)
    assert ok is True and rem == STARTER_FREE_CREDITS - 2

    ok, rem = ledger.consume("u1", 5)
    assert ok is False and rem == STARTER_FREE_CREDITS - 2

    assert ledger.refund("u1", 1) == STARTER_FREE_CREDITS - 1

    added, bal = ledger.redeem_pack("u1", "com.themestudio.credits.30", "txn_abc")
    assert added == 30 and bal == (STARTER_FREE_CREDITS - 1) + 30

    # Duplicate transaction is a no-op
    added2, bal2 = ledger.redeem_pack("u1", "com.themestudio.credits.30", "txn_abc")
    assert added2 == 0 and bal2 == bal

    with pytest.raises(ValueError):
        ledger.redeem_pack("u1", "com.themestudio.unknown", "txn_bad")


@pytest.mark.anyio
async def test_verify_gemini_api_key_rejects_short_key() -> None:
    valid, msg = await verify_gemini_api_key("short")
    assert valid is False
    assert "short" in msg.lower()
