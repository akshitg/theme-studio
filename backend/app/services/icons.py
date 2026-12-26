from __future__ import annotations

import io
import logging
import math
from pathlib import Path
from typing import Optional

from PIL import Image, ImageDraw, ImageFilter, ImageOps

from app.config import settings
from app.models import AppIconEntry, CatalogApp, Palette
from app.services.wallpapers import hex_to_rgb

logger = logging.getLogger(__name__)

ICON_SIZE = 512


def _draw_glyph(draw: ImageDraw.ImageDraw, app_id: str, size: int, fg: tuple[int, int, int], accent: tuple[int, int, int]) -> None:
    """Draw clean, recognizable geometric glyphs for procedural/composited icons."""
    cx, cy = size // 2, size // 2
    r = int(size * 0.23)
    stroke = max(14, size // 24)

    if "phone" in app_id.lower():
        draw.arc((cx - r, cy - r, cx + r, cy + r), start=200, end=340, fill=fg, width=stroke + 6)
        draw.ellipse((cx - r - 10, cy - 10, cx - r + 42, cy + 42), fill=accent)
        draw.ellipse((cx + r - 42, cy - 10, cx + r + 10, cy + 42), fill=accent)
    elif "sms" in app_id.lower() or "whatsapp" in app_id.lower():
        draw.rounded_rectangle((cx - r, cy - int(r * 0.8), cx + r, cy + int(r * 0.65)), radius=42, fill=fg)
        draw.polygon([(cx - r // 2, cy + int(r * 0.55)), (cx - r + 10, cy + r), (cx, cy + int(r * 0.6))], fill=fg)
        draw.ellipse((cx - 48, cy - 20, cx - 20, cy + 8), fill=accent)
        draw.ellipse((cx - 14, cy - 20, cx + 14, cy + 8), fill=accent)
        draw.ellipse((cx + 20, cy - 20, cx + 48, cy + 8), fill=accent)
    elif "safari" in app_id.lower():
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), outline=fg, width=stroke)
        draw.polygon([(cx, cy - r + 26), (cx + 28, cy), (cx, cy + r - 26), (cx - 28, cy)], fill=accent)
    elif "camera" in app_id.lower() or "instagram" in app_id.lower():
        draw.rounded_rectangle((cx - r, cy - int(r * 0.78), cx + r, cy + int(r * 0.78)), radius=36, outline=fg, width=stroke)
        draw.ellipse((cx - r // 2, cy - r // 2, cx + r // 2, cy + r // 2), outline=accent, width=stroke)
        draw.ellipse((cx + r - 52, cy - int(r * 0.62), cx + r - 24, cy - int(r * 0.34)), fill=fg)
    elif "mail" in app_id.lower():
        draw.rounded_rectangle((cx - r, cy - int(r * 0.7), cx + r, cy + int(r * 0.7)), radius=24, outline=fg, width=stroke)
        draw.line([(cx - r + 14, cy - int(r * 0.55)), (cx, cy + 12), (cx + r - 14, cy - int(r * 0.55))], fill=accent, width=stroke)
    elif "notes" in app_id.lower():
        draw.rounded_rectangle((cx - int(r * 0.82), cy - r, cx + int(r * 0.82), cy + r), radius=24, outline=fg, width=stroke)
        for dy in (-44, 0, 44):
            draw.line([(cx - r // 2, cy + dy), (cx + r // 2, cy + dy)], fill=accent, width=stroke // 2)
    elif "cal" in app_id.lower():
        draw.rounded_rectangle((cx - r, cy - int(r * 0.85), cx + r, cy + int(r * 0.9)), radius=26, outline=fg, width=stroke)
        draw.rectangle((cx - r + 8, cy - int(r * 0.85) + 8, cx + r - 8, cy - int(r * 0.32)), fill=accent)
    elif "maps" in app_id.lower():
        draw.ellipse((cx - int(r * 0.65), cy - r, cx + int(r * 0.65), cy + int(r * 0.3)), fill=accent)
        draw.polygon([(cx - int(r * 0.55), cy + 10), (cx + int(r * 0.55), cy + 10), (cx, cy + r)], fill=accent)
        draw.ellipse((cx - 32, cy - int(r * 0.55), cx + 32, cy - int(r * 0.55) + 64), fill=fg)
    elif "weather" in app_id.lower():
        draw.ellipse((cx - int(r * 0.15), cy - r, cx + int(r * 0.85), cy), fill=accent)
        draw.rounded_rectangle((cx - r, cy - 16, cx + int(r * 0.72), cy + int(r * 0.72)), radius=48, fill=fg)
    elif "spotify" in app_id.lower():
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), outline=fg, width=stroke)
        for offset in (-30, 6, 42):
            draw.arc((cx - r + 32, cy + offset - 20, cx + r - 32, cy + offset + 54), start=205, end=335, fill=accent, width=stroke - 2)
    elif "youtube" in app_id.lower():
        draw.rounded_rectangle((cx - r, cy - int(r * 0.72), cx + r, cy + int(r * 0.72)), radius=38, fill=fg)
        draw.polygon([(cx - 28, cy - 42), (cx - 28, cy + 42), (cx + 48, cy)], fill=accent)
    elif "timer" in app_id.lower() or "clock" in app_id.lower():
        draw.ellipse((cx - r, cy - r, cx + r, cy + r), outline=fg, width=stroke)
        draw.line([(cx, cy), (cx, cy - int(r * 0.6))], fill=accent, width=stroke)
        draw.line([(cx, cy), (cx + int(r * 0.48), cy + 20)], fill=fg, width=stroke)
    elif "preferences" in app_id.lower():
        draw.ellipse((cx - int(r * 0.72), cy - int(r * 0.72), cx + int(r * 0.72), cy + int(r * 0.72)), outline=fg, width=stroke + 4)
        draw.ellipse((cx - 34, cy - 34, cx + 34, cy + 34), fill=accent)
    else:
        # Clean abstract prism/flower emblem for Photos or custom apps.
        for i in range(6):
            angle = i * math.pi / 3
            px = cx + int(math.cos(angle) * r * 0.52)
            py = cy + int(math.sin(angle) * r * 0.52)
            col = fg if i % 2 == 0 else accent
            draw.ellipse((px - 38, py - 38, px + 38, py + 38), fill=col)


def _render_single_icon(
    app: CatalogApp,
    palette: Palette,
    texture_tile: Optional[Image.Image] = None,
) -> Image.Image:
    surface = hex_to_rgb(palette.surface)
    primary = hex_to_rgb(palette.primary)
    accent = hex_to_rgb(palette.accent)
    fg = hex_to_rgb(palette.text_on_surface)

    if texture_tile is not None:
        base = texture_tile.copy().convert("RGBA")
        scrim = Image.new("RGBA", (ICON_SIZE, ICON_SIZE), (*surface, 120))
        img = Image.alpha_composite(base, scrim)
    else:
        img = Image.new("RGBA", (ICON_SIZE, ICON_SIZE), (*surface, 255))
        draw_bg = ImageDraw.Draw(img)
        # Diagonal subtle glow inside tile
        draw_bg.ellipse((-120, -120, 340, 340), fill=(*primary, 95))
        draw_bg.ellipse((200, 220, 620, 620), fill=(*accent, 75))
        img = img.filter(ImageFilter.GaussianBlur(radius=48))

    # Inner glass border + glyph
    overlay = Image.new("RGBA", (ICON_SIZE, ICON_SIZE), (0, 0, 0, 0))
    odraw = ImageDraw.Draw(overlay)
    odraw.rounded_rectangle(
        (28, 28, ICON_SIZE - 28, ICON_SIZE - 28),
        radius=96,
        outline=(*fg, 48),
        width=6,
    )
    _draw_glyph(odraw, app.app_id, ICON_SIZE, fg, accent)
    return Image.alpha_composite(img, overlay).convert("RGB")


def _slice_sprite_sheet(sheet_bytes: bytes, apps: list[CatalogApp], output_dir: Path) -> list[AppIconEntry]:
    """Slice a generated 4x4 sprite sheet into individual 512x512 PNG icons."""
    sheet = Image.open(io.BytesIO(sheet_bytes)).convert("RGB")
    cols = 4
    rows = max(1, math.ceil(len(apps) / cols))
    cell_w = sheet.width // cols
    cell_h = sheet.height // rows

    entries: list[AppIconEntry] = []
    for idx, app in enumerate(apps):
        r, c = divmod(idx, cols)
        # Trim 6% inset margin to remove grid gutters cleanly
        mx = int(cell_w * 0.06)
        my = int(cell_h * 0.06)
        crop = sheet.crop((c * cell_w + mx, r * cell_h + my, (c + 1) * cell_w - mx, (r + 1) * cell_h - my))
        icon = ImageOps.fit(crop, (ICON_SIZE, ICON_SIZE), method=Image.Resampling.LANCZOS)
        filename = f"icon_{idx:02d}_{app.app_id.split('.')[-1].lower()}.png"
        icon.save(output_dir / filename, format="PNG", optimize=True)
        entries.append(
            AppIconEntry(
                app_id=app.app_id,
                display_name=app.display_name,
                url_scheme=app.url_scheme,
                glyph_hint=app.glyph_hint,
                filename=filename,
            )
        )
    return entries


def _assemble_sprite_sheet(icon_paths: list[Path], output_path: Path) -> None:
    cols = 4
    rows = max(1, math.ceil(len(icon_paths) / cols))
    thumb = 256
    sheet = Image.new("RGB", (cols * thumb, rows * thumb), (16, 18, 24))
    for idx, path in enumerate(icon_paths):
        r, c = divmod(idx, cols)
        tile = Image.open(path).convert("RGB").resize((thumb, thumb), Image.Resampling.LANCZOS)
        sheet.paste(tile, (c * thumb, r * thumb))
    sheet.save(output_path, format="PNG", optimize=True)


async def generate_icon_pack(
    apps: list[CatalogApp],
    style_prompt: str,
    palette: Palette,
    output_dir: Path,
    user_icon_texture_bytes: Optional[bytes] = None,
    api_key: Optional[str] = None,
) -> tuple[list[AppIconEntry], str]:
    """Generate a cohesive iOS icon pack via Gemini sprite-sheet or user texture compositing."""
    output_dir.mkdir(parents=True, exist_ok=True)
    sheet_filename = "icon_pack_sheet.png"

    # If user uploaded a custom icon texture/image, composite clean glyphs directly over it.
    if user_icon_texture_bytes is not None:
        texture_tile = ImageOps.fit(
            Image.open(io.BytesIO(user_icon_texture_bytes)).convert("RGB"),
            (ICON_SIZE, ICON_SIZE),
            method=Image.Resampling.LANCZOS,
        )
        entries: list[AppIconEntry] = []
        icon_paths: list[Path] = []
        for idx, app in enumerate(apps):
            icon = _render_single_icon(app, palette, texture_tile=texture_tile)
            filename = f"icon_{idx:02d}_{app.app_id.split('.')[-1].lower()}.png"
            path = output_dir / filename
            icon.save(path, format="PNG", optimize=True)
            icon_paths.append(path)
            entries.append(
                AppIconEntry(
                    app_id=app.app_id,
                    display_name=app.display_name,
                    url_scheme=app.url_scheme,
                    glyph_hint=app.glyph_hint,
                    filename=filename,
                )
            )
        _assemble_sprite_sheet(icon_paths, output_dir / sheet_filename)
        return entries, sheet_filename

    # Try Gemini native image generation for a unified 4x4 sprite sheet to eliminate style drift.
    effective_key = (api_key or settings.gemini_api_key).strip()
    if effective_key and len(apps) <= 16:
        try:
            from google import genai
            from google.genai import types

            client = genai.Client(api_key=effective_key)
            grid_desc = ", ".join(f"{i+1}. {a.display_name} ({a.glyph_hint})" for i, a in enumerate(apps))
            prompt = (
                f"Create a perfectly aligned 4x4 square grid sprite sheet of 16 cohesive iOS app icons. "
                f"Style: {style_prompt}. "
                f"Unified color palette: surface {palette.surface}, primary {palette.primary}, accent {palette.accent}. "
                f"Each cell fills its tile cleanly with centered iconic symbol, no text labels, no letters, consistent lighting. "
                f"Grid order left-to-right top-to-bottom: {grid_desc}."
            )
            response = client.models.generate_content(
                model=settings.gemini_image_model,
                contents=[prompt],
                config=types.GenerateContentConfig(response_modalities=["IMAGE"]),
            )
            for candidate in response.candidates or []:
                for part in candidate.content.parts or []:
                    if part.inline_data and part.inline_data.data:
                        (output_dir / sheet_filename).write_bytes(part.inline_data.data)
                        entries = _slice_sprite_sheet(part.inline_data.data, apps, output_dir)
                        return entries, sheet_filename
        except Exception as exc:
            logger.warning("Gemini icon sheet generation fell back to procedural renderer: %s", exc)

    # Procedural high-contrast vector-style fallback pack.
    entries = []
    icon_paths = []
    for idx, app in enumerate(apps):
        icon = _render_single_icon(app, palette)
        filename = f"icon_{idx:02d}_{app.app_id.split('.')[-1].lower()}.png"
        path = output_dir / filename
        icon.save(path, format="PNG", optimize=True)
        icon_paths.append(path)
        entries.append(
            AppIconEntry(
                app_id=app.app_id,
                display_name=app.display_name,
                url_scheme=app.url_scheme,
                glyph_hint=app.glyph_hint,
                filename=filename,
            )
        )
    _assemble_sprite_sheet(icon_paths, output_dir / sheet_filename)
    return entries, sheet_filename
