from __future__ import annotations

from datetime import datetime, timezone
from enum import Enum
from typing import Literal, Optional

from pydantic import BaseModel, Field, model_validator


class SlotSource(str, Enum):
    AI = "ai"
    USER_UPLOAD = "user_upload"
    DERIVED = "derived"


class SlotName(str, Enum):
    LOCK_SCREEN = "lock_screen"
    HOME_SCREEN = "home_screen"
    ICON_PACK = "icon_pack"
    RINGTONE = "ringtone"


class ThemeStatus(str, Enum):
    QUEUED = "queued"
    PLANNING = "planning"
    GENERATING = "generating"
    READY = "ready"
    FAILED = "failed"


class WidgetStyle(str, Enum):
    GLASS_DARK = "glass_dark"
    GLASS_LIGHT = "glass_light"
    SOLID_TINT = "solid_tint"
    MINIMAL = "minimal"


class Palette(BaseModel):
    primary: str = Field(..., description="Primary hex color, e.g. #D97736")
    accent: str = Field(..., description="Accent hex color, e.g. #2E86AB")
    surface: str = Field(..., description="Background/surface hex color, e.g. #14161F")
    text_on_surface: str = Field(..., description="High-contrast foreground text hex color")
    widget_style: WidgetStyle = Field(default=WidgetStyle.GLASS_DARK)


class WallpaperSlot(BaseModel):
    source: SlotSource
    asset_url: Optional[str] = None
    filename: Optional[str] = None
    prompt_used: Optional[str] = None
    clock_contrast: Literal["light", "dark"] = "light"
    locked: bool = False


class AppIconEntry(BaseModel):
    app_id: str
    display_name: str
    url_scheme: str
    glyph_hint: str
    asset_url: Optional[str] = None
    filename: Optional[str] = None


class IconPackSlot(BaseModel):
    source: SlotSource
    style_prompt: Optional[str] = None
    sprite_sheet_url: Optional[str] = None
    profile_url: Optional[str] = None
    icons: list[AppIconEntry] = Field(default_factory=list)
    locked: bool = False


class RingtoneSlot(BaseModel):
    source: SlotSource
    audio_prompt: Optional[str] = None
    bpm: Optional[int] = None
    mood: Optional[str] = None
    duration_sec: Optional[float] = None
    ringtone_url: Optional[str] = None
    ringtone_filename: Optional[str] = None
    alert_tone_url: Optional[str] = None
    alert_tone_filename: Optional[str] = None
    locked: bool = False


class ReferenceLink(BaseModel):
    provider: Literal["google_search", "youtube"]
    title: str
    url: str
    summary: Optional[str] = None


class ThemeSlots(BaseModel):
    lock_screen: WallpaperSlot
    home_screen: WallpaperSlot
    icon_pack: IconPackSlot
    ringtone: RingtoneSlot


class ThemeManifest(BaseModel):
    theme_id: str
    title: str
    description: str = ""
    status: ThemeStatus = ThemeStatus.QUEUED
    prompt: Optional[str] = None
    billing_mode: Literal["managed", "byok", "upload_free"] = "managed"
    contains_user_media: bool = False
    is_shareable: bool = True
    device_width: int = 1290
    device_height: int = 2796
    palette: Palette
    slots: ThemeSlots
    references: list[ReferenceLink] = Field(default_factory=list)
    error: Optional[str] = None
    created_at: datetime = Field(default_factory=lambda: datetime.now(timezone.utc))
    updated_at: datetime = Field(default_factory=lambda: datetime.now(timezone.utc))

    @model_validator(mode="after")
    def enforce_user_media_privacy(self) -> "ThemeManifest":
        """Any theme containing user-uploaded media stays strictly private and non-shareable."""
        slot_sources = (
            self.slots.lock_screen.source,
            self.slots.home_screen.source,
            self.slots.icon_pack.source,
            self.slots.ringtone.source,
        )
        if SlotSource.USER_UPLOAD in slot_sources:
            self.contains_user_media = True
        if self.contains_user_media:
            self.is_shareable = False
        return self


class ThemeDirectionPlan(BaseModel):
    """Structured design system returned by Gemini before media generation."""

    title: str = Field(..., description="Short evocative theme title (2-4 words)")
    description: str = Field(..., description="One-sentence aesthetic summary")
    palette: Palette
    lock_screen_prompt: str = Field(
        ...,
        description=(
            "Detailed portrait wallpaper prompt with uncluttered upper third for the iOS Lock Screen clock"
        ),
    )
    home_screen_prompt: str = Field(
        ...,
        description="Quieter complementary Home Screen wallpaper prompt for strong app icon legibility",
    )
    icon_style_prompt: str = Field(
        ...,
        description="Unified visual language for a cohesive 4x4 grid of rounded-square iOS app icons",
    )
    ringtone_prompt: str = Field(
        ...,
        description=(
            "Original instrumental music prompt for Lyria (genre, instruments, tempo, mood, clean intro)"
        ),
    )
    bpm: int = Field(default=105, ge=50, le=180)
    audio_mood: str = Field(default="warm atmospheric")


class CatalogApp(BaseModel):
    app_id: str
    display_name: str
    url_scheme: str
    glyph_hint: str
    category: str


class RegenerateSlotRequest(BaseModel):
    prompt_override: Optional[str] = None
    use_search_grounding: bool = True
