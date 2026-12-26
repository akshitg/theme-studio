from __future__ import annotations

import colorsys
import hashlib
import io
import logging
import math
from pathlib import Path
from typing import Literal, Optional

from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageOps

from app.config import settings
from app.models import Palette, WidgetStyle

logger = logging.getLogger(__name__)


def hex_to_rgb(hex_color: str) -> tuple[int, int, int]:
    cleaned = hex_color.strip().lstrip("#")
    if len(cleaned) != 6:
        return (40, 44, 62)
    return (int(cleaned[0:2], 16), int(cleaned[2:4], 16), int(cleaned[4:6], 16))


def rgb_to_hex(rgb: tuple[int, int, int]) -> str:
    return f"#{rgb[0]:02X}{rgb[1]:02X}{rgb[2]:02X}"


def relative_luminance(rgb: tuple[int, int, int]) -> float:
    return (0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]) / 255.0


def extract_palette_from_image(image_bytes: bytes) -> Palette:
    """Extract a cohesive Palette directly from a user-uploaded image."""
    img = Image.open(io.BytesIO(image_bytes)).convert("RGB")
    small = img.resize((64, 64), Image.Resampling.BILINEAR)
    quantized = small.quantize(colors=6, method=Image.Quantize.MEDIANCUT)
    raw_palette = quantized.getpalette() or []
    counts = sorted(quantized.getcolors() or [], reverse=True)

    colors: list[tuple[int, int, int]] = []
    for _, idx in counts:
        base = idx * 3
        if base + 2 < len(raw_palette):
            colors.append((raw_palette[base], raw_palette[base + 1], raw_palette[base + 2]))

    if not colors:
        return Palette(
            primary="#5B8DEF",
            accent="#F4A261",
            surface="#141824",
            text_on_surface="#F8FAFC",
            widget_style=WidgetStyle.GLASS_DARK,
        )

    # Pick darkest color for surface and most saturated colors for primary/accent.
    sorted_by_lum = sorted(colors, key=relative_luminance)
    surface_rgb = sorted_by_lum[0]

    def saturation(rgb: tuple[int, int, int]) -> float:
        _, _, s = colorsys.rgb_to_hls(rgb[0] / 255.0, rgb[1] / 255.0, rgb[2] / 255.0)
        return s

    sorted_by_sat = sorted(colors, key=saturation, reverse=True)
    primary_rgb = sorted_by_sat[0]
    accent_rgb = sorted_by_sat[1] if len(sorted_by_sat) > 1 else sorted_by_lum[-1]

    is_dark = relative_luminance(surface_rgb) < 0.52
    return Palette(
        primary=rgb_to_hex(primary_rgb),
        accent=rgb_to_hex(accent_rgb),
        surface=rgb_to_hex(surface_rgb),
        text_on_surface="#F8FAFC" if is_dark else "#111827",
        widget_style=WidgetStyle.GLASS_DARK if is_dark else WidgetStyle.GLASS_LIGHT,
    )


def estimate_clock_contrast(img: Image.Image) -> Literal["light", "dark"]:
    """Inspect the upper-third Lock Screen clock zone to choose light or dark clock text."""
    w, h = img.size
    clock_region = img.crop((0, int(h * 0.08), w, int(h * 0.34))).convert("RGB")
    avg = clock_region.resize((1, 1), Image.Resampling.BILINEAR).getpixel((0, 0))
    return "light" if relative_luminance(avg) < 0.56 else "dark"


def process_uploaded_wallpaper(
    image_bytes: bytes,
    output_path: Path,
    width: int = 1290,
    height: int = 2796,
) -> Literal["light", "dark"]:
    """Center-crop and resize a user-uploaded wallpaper to the target iPhone aspect ratio."""
    img = Image.open(io.BytesIO(image_bytes)).convert("RGB")
    fitted = ImageOps.fit(img, (width, height), method=Image.Resampling.LANCZOS)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    fitted.save(output_path, format="PNG", optimize=True)
    return estimate_clock_contrast(fitted)


def derive_home_screen_wallpaper(
    lock_screen_path: Path,
    output_path: Path,
    palette: Palette,
) -> Literal["light", "dark"]:
    """Create a calmer blurred & tinted Home Screen pair from a Lock Screen wallpaper."""
    img = Image.open(lock_screen_path).convert("RGB")
    blurred = img.filter(ImageFilter.GaussianBlur(radius=34))
    blurred = ImageEnhance.Brightness(blurred).enhance(0.78)

    tint = Image.new("RGB", blurred.size, hex_to_rgb(palette.surface))
    paired = Image.blend(blurred, tint, alpha=0.22)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    paired.save(output_path, format="PNG", optimize=True)
    return estimate_clock_contrast(paired)


def _render_procedural_wallpaper(
    prompt: str,
    palette: Palette,
    width: int,
    height: int,
    calm: bool = False,
) -> Image.Image:
    """High-resolution procedural fallback wallpaper when GEMINI_API_KEY is not configured."""
    surface = hex_to_rgb(palette.surface)
    primary = hex_to_rgb(palette.primary)
    accent = hex_to_rgb(palette.accent)
    seed = int(hashlib.sha256(prompt.encode("utf-8")).hexdigest()[:8], 16)

    # Render at half-res then upscale cleanly for speed.
    rw, rh = max(360, width // 2), max(780, height // 2)
    img = Image.new("RGB", (rw, rh), surface)
    draw = ImageDraw.Draw(img, "RGBA")

    # Vertical atmospheric gradient keeping top area smooth for Lock Screen clock.
    for y in range(rh):
        t = y / max(1, rh - 1)
        blend = 0.25 if calm else 0.55
        r = int(surface[0] * (1 - t * blend) + primary[0] * (t * blend))
        g = int(surface[1] * (1 - t * blend) + primary[1] * (t * blend))
        b = int(surface[2] * (1 - t * blend) + primary[2] * (t * blend))
        draw.line([(0, y), (rw, y)], fill=(r, g, b))

    # Layered translucent orbs & horizon waves.
    orb_count = 3 if calm else 6
    for i in range(orb_count):
        angle = ((seed >> (i * 3)) % 360) * math.pi / 180.0
        cx = int(rw * (0.2 + 0.6 * ((math.sin(angle + i) + 1) / 2)))
        cy = int(rh * (0.42 + 0.45 * ((math.cos(angle + i * 1.3) + 1) / 2)))
        radius = int(rw * (0.35 + 0.28 * ((i % 3) / 2)))
        color = primary if i % 2 == 0 else accent
        alpha = 55 if calm else 95
        draw.ellipse((cx - radius, cy - radius, cx + radius, cy + radius), fill=(*color, alpha))

    img = img.filter(ImageFilter.GaussianBlur(radius=42 if calm else 26))

    # Subtle geometric horizon arc in lower half for visual focal interest.
    if not calm:
        overlay = Image.new("RGBA", (rw, rh), (0, 0, 0, 0))
        odraw = ImageDraw.Draw(overlay)
        odraw.ellipse(
            (-rw * 0.25, rh * 0.58, rw * 1.25, rh * 1.28),
            fill=(*accent, 52),
            outline=(*primary, 130),
            width=4,
        )
        img = Image.alpha_composite(img.convert("RGBA"), overlay).convert("RGB")

    return img.resize((width, height), Image.Resampling.LANCZOS)


async def generate_wallpaper(
    prompt: str,
    palette: Palette,
    output_path: Path,
    width: int = 1290,
    height: int = 2796,
    calm: bool = False,
    reference_image_bytes: Optional[bytes] = None,
    api_key: Optional[str] = None,
) -> Literal["light", "dark"]:
    """Generate a wallpaper via Gemini native image generation, with procedural fallback."""
    output_path.parent.mkdir(parents=True, exist_ok=True)
    effective_key = (api_key or settings.gemini_api_key).strip()

    if effective_key:
        try:
            from google import genai
            from google.genai import types

            client = genai.Client(api_key=effective_key)
            full_prompt = (
                f"{prompt}. Portrait iPhone wallpaper ({width}x{height} aspect ratio). "
                f"Color palette anchored on {palette.surface}, {palette.primary}, and {palette.accent}. "
                + (
                    "Soft, minimal, low-clutter composition suitable behind Home Screen app icons. "
                    if calm
                    else "Clean uncluttered upper third for the iOS Lock Screen clock and date. "
                )
                + "No text, no watermarks, no UI overlays."
            )

            contents: list[object] = [full_prompt]
            if reference_image_bytes:
                contents.append(types.Part.from_bytes(data=reference_image_bytes, mime_type="image/jpeg"))

            response = client.models.generate_content(
                model=settings.gemini_image_model,
                contents=contents,
                config=types.GenerateContentConfig(response_modalities=["IMAGE"]),
            )
            for candidate in response.candidates or []:
                for part in candidate.content.parts or []:
                    if part.inline_data and part.inline_data.data:
                        return process_uploaded_wallpaper(part.inline_data.data, output_path, width, height)
        except Exception as exc:
            logger.warning("Gemini wallpaper generation fell back to procedural renderer: %s", exc)

    img = _render_procedural_wallpaper(prompt, palette, width, height, calm=calm)
    img.save(output_path, format="PNG", optimize=True)
    return estimate_clock_contrast(img)
