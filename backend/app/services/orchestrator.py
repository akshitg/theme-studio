from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import uuid
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import AsyncIterator, Optional

from app.catalog import select_catalog_apps
from app.config import settings
from app.models import (
    IconPackSlot,
    Palette,
    ReferenceLink,
    RingtoneSlot,
    SlotName,
    SlotSource,
    ThemeDirectionPlan,
    ThemeManifest,
    ThemeSlots,
    ThemeStatus,
    WallpaperSlot,
    WidgetStyle,
)
from app.services.audio import generate_ringtone, process_uploaded_audio
from app.services.icons import generate_icon_pack
from app.services.mobileconfig import build_mobileconfig_profile
from app.services.wallpapers import (
    derive_home_screen_wallpaper,
    extract_palette_from_image,
    generate_wallpaper,
    process_uploaded_wallpaper,
)
from app.services.youtube import search_youtube_inspiration

logger = logging.getLogger(__name__)


@dataclass
class UploadedMediaBundle:
    lock_screen_bytes: Optional[bytes] = None
    home_screen_bytes: Optional[bytes] = None
    icon_texture_bytes: Optional[bytes] = None
    audio_bytes: Optional[bytes] = None
    audio_filename: str = "upload.m4a"
    audio_trim_start: float = 0.0
    audio_trim_duration: Optional[float] = None

    @property
    def has_any(self) -> bool:
        return any(
            x is not None
            for x in (
                self.lock_screen_bytes,
                self.home_screen_bytes,
                self.icon_texture_bytes,
                self.audio_bytes,
            )
        )


class ThemeOrchestrator:
    """Coordinates prompt-only, upload-only, and hybrid iOS theme builds."""

    def __init__(self, storage_dir: Optional[Path] = None, base_url: Optional[str] = None) -> None:
        self.storage_dir = (storage_dir or settings.storage_dir).resolve()
        self.storage_dir.mkdir(parents=True, exist_ok=True)
        self.base_url = (base_url or settings.base_url).rstrip("/")
        self._event_queues: dict[str, list[asyncio.Queue[dict]]] = {}

    def theme_dir(self, theme_id: str) -> Path:
        return self.storage_dir / theme_id

    def manifest_path(self, theme_id: str) -> Path:
        return self.theme_dir(theme_id) / "manifest.json"

    def asset_url(self, theme_id: str, filename: str) -> str:
        return f"{self.base_url}/api/v1/themes/{theme_id}/assets/{filename}"

    def profile_url(self, theme_id: str) -> str:
        return f"{self.base_url}/api/v1/themes/{theme_id}/profile.mobileconfig"

    def save_manifest(self, manifest: ThemeManifest) -> None:
        manifest.updated_at = datetime.now(timezone.utc)
        tdir = self.theme_dir(manifest.theme_id)
        tdir.mkdir(parents=True, exist_ok=True)
        self.manifest_path(manifest.theme_id).write_text(
            manifest.model_dump_json(indent=2),
            encoding="utf-8",
        )

    def load_manifest(self, theme_id: str) -> Optional[ThemeManifest]:
        path = self.manifest_path(theme_id)
        if not path.exists():
            return None
        return ThemeManifest.model_validate_json(path.read_text(encoding="utf-8"))

    def list_manifests(self) -> list[ThemeManifest]:
        manifests: list[ThemeManifest] = []
        for entry in sorted(self.storage_dir.iterdir(), reverse=True):
            mpath = entry / "manifest.json"
            if mpath.is_file():
                try:
                    manifests.append(ThemeManifest.model_validate_json(mpath.read_text(encoding="utf-8")))
                except Exception:
                    continue
        manifests.sort(key=lambda m: m.created_at, reverse=True)
        return manifests

    def _emit(self, theme_id: str, event: str, data: dict) -> None:
        payload = {"event": event, "data": data}
        for q in self._event_queues.get(theme_id, []):
            q.put_nowait(payload)

    async def subscribe(self, theme_id: str) -> AsyncIterator[dict]:
        q: asyncio.Queue[dict] = asyncio.Queue()
        self._event_queues.setdefault(theme_id, []).append(q)
        try:
            current = self.load_manifest(theme_id)
            if current:
                yield {"event": "snapshot", "data": current.model_dump(mode="json")}
                if current.status in (ThemeStatus.READY, ThemeStatus.FAILED):
                    return
            while True:
                item = await asyncio.wait_for(q.get(), timeout=90.0)
                yield item
                if item.get("event") in ("ready", "failed"):
                    break
        except asyncio.TimeoutError:
            yield {"event": "heartbeat", "data": {"status": "timeout"}}
        finally:
            queues = self._event_queues.get(theme_id, [])
            if q in queues:
                queues.remove(q)

    def _fallback_direction_plan(
        self,
        prompt: Optional[str],
        uploaded: UploadedMediaBundle,
    ) -> ThemeDirectionPlan:
        seed_image = uploaded.lock_screen_bytes or uploaded.home_screen_bytes or uploaded.icon_texture_bytes
        if seed_image is not None:
            palette = extract_palette_from_image(seed_image)
        else:
            palette = self._palette_from_prompt(prompt or "Midnight Horizon")

        clean_prompt = (prompt or "Custom Personal Theme").strip()
        title_words = [w.capitalize() for w in clean_prompt.replace(",", " ").split()[:3]]
        title = " ".join(title_words) if title_words else "Personal Studio Theme"

        return ThemeDirectionPlan(
            title=title,
            description=f"Unified iOS theme inspired by {clean_prompt}.",
            palette=palette,
            lock_screen_prompt=f"{clean_prompt}, atmospheric editorial wallpaper, spacious sky for clock",
            home_screen_prompt=f"{clean_prompt}, soft minimal backdrop for crisp icon legibility",
            icon_style_prompt=f"Cohesive minimalist glass icons matching {clean_prompt}",
            ringtone_prompt=f"Warm instrumental ringtone motif capturing the mood of {clean_prompt}",
            bpm=104,
            audio_mood="warm atmospheric",
        )

    def _palette_from_prompt(self, prompt: str) -> Palette:
        lower = prompt.lower()
        presets: list[tuple[tuple[str, ...], Palette]] = [
            (
                ("tokyo", "cyber", "neon", "synth", "night", "jazz", "rain"),
                Palette(primary="#E87A3E", accent="#38BDF8", surface="#111524", text_on_surface="#F8FAFC", widget_style=WidgetStyle.GLASS_DARK),
            ),
            (
                ("forest", "ghibli", "nature", "botanical", "moss", "sage"),
                Palette(primary="#4D8B55", accent="#E9C46A", surface="#16241B", text_on_surface="#F4F8F2", widget_style=WidgetStyle.GLASS_DARK),
            ),
            (
                ("dune", "desert", "sand", "sunset", "warm", "terracotta"),
                Palette(primary="#D97736", accent="#F4B942", surface="#241712", text_on_surface="#FFF8F0", widget_style=WidgetStyle.GLASS_DARK),
            ),
            (
                ("pastel", "minimal", "cream", "cloud", "linen", "sakura"),
                Palette(primary="#D88C9A", accent="#8E9AAF", surface="#F5EFE6", text_on_surface="#1F242D", widget_style=WidgetStyle.GLASS_LIGHT),
            ),
        ]
        for keywords, palette in presets:
            if any(k in lower for k in keywords):
                return palette

        digest = hashlib.sha256(prompt.encode("utf-8")).digest()
        primary = f"#{digest[0]:02X}{max(90, digest[1]):02X}{max(110, digest[2]):02X}"
        accent = f"#{max(120, digest[3]):02X}{max(120, digest[4]):02X}{digest[5]:02X}"
        return Palette(
            primary=primary,
            accent=accent,
            surface="#141824",
            text_on_surface="#F8FAFC",
            widget_style=WidgetStyle.GLASS_DARK,
        )

    async def _plan_theme_direction(
        self,
        prompt: Optional[str],
        uploaded: UploadedMediaBundle,
        use_search_grounding: bool,
        use_youtube_inspiration: bool,
        api_key: Optional[str] = None,
    ) -> tuple[ThemeDirectionPlan, list[ReferenceLink]]:
        references: list[ReferenceLink] = []
        if prompt and use_youtube_inspiration:
            references.extend(await search_youtube_inspiration(prompt))

        effective_key = (api_key or settings.gemini_api_key).strip()
        # Pure upload-only mode with no prompt needs no LLM call unless AI slots are requested.
        if not effective_key or (not prompt and uploaded.lock_screen_bytes and uploaded.audio_bytes):
            return self._fallback_direction_plan(prompt, uploaded), references

        try:
            from google import genai
            from google.genai import types

            client = genai.Client(api_key=effective_key)
            yt_context = ""
            if references:
                yt_context = "\nYouTube mood references (inspiration only):\n" + "\n".join(
                    f"- {r.title}: {r.summary or r.url}" for r in references
                )

            instruction = (
                "You are an expert iOS visual and audio theme director. "
                "Design a cohesive, original iOS theme (palette, Lock Screen wallpaper prompt, "
                "quieter Home Screen wallpaper prompt, cohesive icon pack style prompt, and "
                "original royalty-free instrumental ringtone prompt for Lyria). "
                "Never instruct copying trademarked logos or copyrighted songs; create original art "
                "inspired by the mood and aesthetic.\n"
                f"User prompt: {prompt or 'Match the aesthetic of the uploaded personal media.'}"
                f"{yt_context}"
            )
            contents: list[object] = [instruction]
            ref_img = uploaded.lock_screen_bytes or uploaded.home_screen_bytes or uploaded.icon_texture_bytes
            if ref_img is not None:
                contents.append(types.Part.from_bytes(data=ref_img, mime_type="image/jpeg"))

            tools = [types.Tool(google_search=types.GoogleSearch())] if (use_search_grounding and prompt) else None
            config = types.GenerateContentConfig(
                response_mime_type="application/json",
                response_schema=ThemeDirectionPlan,
                tools=tools,
            )
            response = client.models.generate_content(
                model=settings.gemini_text_model,
                contents=contents,
                config=config,
            )
            plan = ThemeDirectionPlan.model_validate_json(response.text)

            # Collect Google Search grounding citations if returned by Gemini.
            for candidate in response.candidates or []:
                gm = getattr(candidate, "grounding_metadata", None)
                for chunk in getattr(gm, "grounding_chunks", None) or []:
                    web = getattr(chunk, "web", None)
                    if web and getattr(web, "uri", None):
                        references.append(
                            ReferenceLink(
                                provider="google_search",
                                title=getattr(web, "title", None) or "Google Search Reference",
                                url=web.uri,
                            )
                        )
            return plan, references
        except Exception as exc:
            logger.warning("Gemini direction planning fell back to local planner: %s", exc)
            return self._fallback_direction_plan(prompt, uploaded), references

    def create_initial_manifest(
        self,
        prompt: Optional[str],
        uploaded: UploadedMediaBundle,
        device_width: int = 1290,
        device_height: int = 2796,
        billing_mode: str = "managed",
    ) -> ThemeManifest:
        theme_id = f"thm_{uuid.uuid4().hex[:12]}"
        has_user_media = uploaded.has_any

        lock_source = SlotSource.USER_UPLOAD if uploaded.lock_screen_bytes else SlotSource.AI
        home_source = (
            SlotSource.USER_UPLOAD
            if uploaded.home_screen_bytes
            else (SlotSource.DERIVED if uploaded.lock_screen_bytes else SlotSource.AI)
        )
        icon_source = SlotSource.USER_UPLOAD if uploaded.icon_texture_bytes else SlotSource.AI
        ring_source = SlotSource.USER_UPLOAD if uploaded.audio_bytes else SlotSource.AI

        manifest = ThemeManifest(
            theme_id=theme_id,
            title=(prompt or "Personal Theme")[:48],
            status=ThemeStatus.QUEUED,
            prompt=prompt,
            billing_mode=billing_mode,  # type: ignore[arg-type]
            contains_user_media=has_user_media,
            is_shareable=not has_user_media,
            device_width=device_width,
            device_height=device_height,
            palette=Palette(
                primary="#5B8DEF",
                accent="#F4A261",
                surface="#141824",
                text_on_surface="#F8FAFC",
                widget_style=WidgetStyle.GLASS_DARK,
            ),
            slots=ThemeSlots(
                lock_screen=WallpaperSlot(source=lock_source),
                home_screen=WallpaperSlot(source=home_source),
                icon_pack=IconPackSlot(source=icon_source),
                ringtone=RingtoneSlot(source=ring_source),
            ),
        )
        self.save_manifest(manifest)
        return manifest

    async def build_theme(
        self,
        manifest: ThemeManifest,
        uploaded: UploadedMediaBundle,
        app_ids: Optional[list[str]] = None,
        use_search_grounding: bool = True,
        use_youtube_inspiration: bool = True,
        api_key: Optional[str] = None,
    ) -> ThemeManifest:
        tdir = self.theme_dir(manifest.theme_id)
        tdir.mkdir(parents=True, exist_ok=True)
        apps = select_catalog_apps(app_ids)

        try:
            manifest.status = ThemeStatus.PLANNING
            self.save_manifest(manifest)
            self._emit(manifest.theme_id, "planning", {"status": "planning"})

            plan, references = await self._plan_theme_direction(
                prompt=manifest.prompt,
                uploaded=uploaded,
                use_search_grounding=use_search_grounding,
                use_youtube_inspiration=use_youtube_inspiration,
                api_key=api_key,
            )
            manifest.title = plan.title
            manifest.description = plan.description
            manifest.palette = plan.palette
            manifest.references = references
            manifest.status = ThemeStatus.GENERATING
            self.save_manifest(manifest)
            self._emit(manifest.theme_id, "planned", {"title": manifest.title, "palette": manifest.palette.model_dump()})

            ref_img = uploaded.lock_screen_bytes or uploaded.home_screen_bytes

            async def _build_wallpapers() -> None:
                lock_filename = "lock_screen.png"
                home_filename = "home_screen.png"
                lock_path = tdir / lock_filename
                home_path = tdir / home_filename

                if uploaded.lock_screen_bytes is not None:
                    lock_contrast = process_uploaded_wallpaper(
                        uploaded.lock_screen_bytes, lock_path, manifest.device_width, manifest.device_height
                    )
                    manifest.slots.lock_screen.source = SlotSource.USER_UPLOAD
                else:
                    lock_contrast = await generate_wallpaper(
                        prompt=plan.lock_screen_prompt,
                        palette=plan.palette,
                        output_path=lock_path,
                        width=manifest.device_width,
                        height=manifest.device_height,
                        calm=False,
                        reference_image_bytes=uploaded.home_screen_bytes,
                        api_key=api_key,
                    )
                    manifest.slots.lock_screen.source = SlotSource.AI
                    manifest.slots.lock_screen.prompt_used = plan.lock_screen_prompt

                manifest.slots.lock_screen.filename = lock_filename
                manifest.slots.lock_screen.asset_url = self.asset_url(manifest.theme_id, lock_filename)
                manifest.slots.lock_screen.clock_contrast = lock_contrast

                if uploaded.home_screen_bytes is not None:
                    home_contrast = process_uploaded_wallpaper(
                        uploaded.home_screen_bytes, home_path, manifest.device_width, manifest.device_height
                    )
                    manifest.slots.home_screen.source = SlotSource.USER_UPLOAD
                elif uploaded.lock_screen_bytes is not None:
                    home_contrast = derive_home_screen_wallpaper(lock_path, home_path, plan.palette)
                    manifest.slots.home_screen.source = SlotSource.DERIVED
                else:
                    home_contrast = await generate_wallpaper(
                        prompt=plan.home_screen_prompt,
                        palette=plan.palette,
                        output_path=home_path,
                        width=manifest.device_width,
                        height=manifest.device_height,
                        calm=True,
                        reference_image_bytes=lock_path.read_bytes(),
                        api_key=api_key,
                    )
                    manifest.slots.home_screen.source = SlotSource.AI
                    manifest.slots.home_screen.prompt_used = plan.home_screen_prompt

                manifest.slots.home_screen.filename = home_filename
                manifest.slots.home_screen.asset_url = self.asset_url(manifest.theme_id, home_filename)
                manifest.slots.home_screen.clock_contrast = home_contrast
                self._emit(manifest.theme_id, "slot_ready", {"slot": "wallpapers"})

            async def _build_icons() -> None:
                entries, sheet_filename = await generate_icon_pack(
                    apps=apps,
                    style_prompt=plan.icon_style_prompt,
                    palette=plan.palette,
                    output_dir=tdir,
                    user_icon_texture_bytes=uploaded.icon_texture_bytes,
                    api_key=api_key,
                )
                for icon in entries:
                    if icon.filename:
                        icon.asset_url = self.asset_url(manifest.theme_id, icon.filename)

                manifest.slots.icon_pack.source = (
                    SlotSource.USER_UPLOAD if uploaded.icon_texture_bytes is not None else SlotSource.AI
                )
                manifest.slots.icon_pack.style_prompt = plan.icon_style_prompt
                manifest.slots.icon_pack.sprite_sheet_url = self.asset_url(manifest.theme_id, sheet_filename)
                manifest.slots.icon_pack.profile_url = self.profile_url(manifest.theme_id)
                manifest.slots.icon_pack.icons = entries
                self._emit(manifest.theme_id, "slot_ready", {"slot": "icon_pack"})

            async def _build_audio() -> None:
                if uploaded.audio_bytes is not None:
                    ring_file, alert_file, dur = process_uploaded_audio(
                        audio_bytes=uploaded.audio_bytes,
                        original_filename=uploaded.audio_filename,
                        output_dir=tdir,
                        trim_start_sec=uploaded.audio_trim_start,
                        trim_duration_sec=uploaded.audio_trim_duration,
                    )
                    manifest.slots.ringtone.source = SlotSource.USER_UPLOAD
                else:
                    ring_file, alert_file, dur = await generate_ringtone(
                        audio_prompt=plan.ringtone_prompt,
                        bpm=plan.bpm,
                        output_dir=tdir,
                        reference_image_bytes=ref_img,
                        api_key=api_key,
                    )
                    manifest.slots.ringtone.source = SlotSource.AI
                    manifest.slots.ringtone.audio_prompt = plan.ringtone_prompt
                    manifest.slots.ringtone.bpm = plan.bpm
                    manifest.slots.ringtone.mood = plan.audio_mood

                manifest.slots.ringtone.duration_sec = dur
                manifest.slots.ringtone.ringtone_filename = ring_file
                manifest.slots.ringtone.ringtone_url = self.asset_url(manifest.theme_id, ring_file)
                manifest.slots.ringtone.alert_tone_filename = alert_file
                manifest.slots.ringtone.alert_tone_url = self.asset_url(manifest.theme_id, alert_file)
                self._emit(manifest.theme_id, "slot_ready", {"slot": "ringtone"})

            await asyncio.gather(_build_wallpapers(), _build_icons(), _build_audio())

            # Generate & persist .mobileconfig profile once icons exist.
            profile_bytes = build_mobileconfig_profile(manifest, tdir)
            (tdir / "theme_icons.mobileconfig").write_bytes(profile_bytes)

            # Re-validate privacy invariant after all slots settle.
            manifest = ThemeManifest.model_validate(manifest.model_dump())
            manifest.status = ThemeStatus.READY
            self.save_manifest(manifest)
            self._emit(manifest.theme_id, "ready", manifest.model_dump(mode="json"))
            return manifest

        except Exception as exc:
            logger.exception("Theme build failed for %s", manifest.theme_id)
            manifest.status = ThemeStatus.FAILED
            manifest.error = str(exc)
            self.save_manifest(manifest)
            self._emit(manifest.theme_id, "failed", {"error": str(exc)})
            return manifest

    async def regenerate_slot(
        self,
        theme_id: str,
        slot_name: SlotName,
        prompt_override: Optional[str] = None,
        api_key: Optional[str] = None,
    ) -> ThemeManifest:
        manifest = self.load_manifest(theme_id)
        if manifest is None:
            raise KeyError(f"Theme not found: {theme_id}")
        tdir = self.theme_dir(theme_id)
        effective_prompt = prompt_override or manifest.prompt or manifest.title

        if slot_name == SlotName.LOCK_SCREEN:
            contrast = await generate_wallpaper(
                prompt=effective_prompt,
                palette=manifest.palette,
                output_path=tdir / "lock_screen.png",
                width=manifest.device_width,
                height=manifest.device_height,
                calm=False,
                api_key=api_key,
            )
            manifest.slots.lock_screen.source = SlotSource.AI
            manifest.slots.lock_screen.prompt_used = effective_prompt
            manifest.slots.lock_screen.clock_contrast = contrast
            manifest.slots.lock_screen.filename = "lock_screen.png"
            manifest.slots.lock_screen.asset_url = self.asset_url(theme_id, "lock_screen.png")

        elif slot_name == SlotName.HOME_SCREEN:
            contrast = await generate_wallpaper(
                prompt=effective_prompt,
                palette=manifest.palette,
                output_path=tdir / "home_screen.png",
                width=manifest.device_width,
                height=manifest.device_height,
                calm=True,
                api_key=api_key,
            )
            manifest.slots.home_screen.source = SlotSource.AI
            manifest.slots.home_screen.prompt_used = effective_prompt
            manifest.slots.home_screen.clock_contrast = contrast
            manifest.slots.home_screen.filename = "home_screen.png"
            manifest.slots.home_screen.asset_url = self.asset_url(theme_id, "home_screen.png")

        elif slot_name == SlotName.ICON_PACK:
            apps = select_catalog_apps([i.app_id for i in manifest.slots.icon_pack.icons] or None)
            entries, sheet_filename = await generate_icon_pack(
                apps=apps,
                style_prompt=effective_prompt,
                palette=manifest.palette,
                output_dir=tdir,
                api_key=api_key,
            )
            for icon in entries:
                if icon.filename:
                    icon.asset_url = self.asset_url(theme_id, icon.filename)
            manifest.slots.icon_pack.source = SlotSource.AI
            manifest.slots.icon_pack.style_prompt = effective_prompt
            manifest.slots.icon_pack.sprite_sheet_url = self.asset_url(theme_id, sheet_filename)
            manifest.slots.icon_pack.icons = entries
            (tdir / "theme_icons.mobileconfig").write_bytes(build_mobileconfig_profile(manifest, tdir))

        elif slot_name == SlotName.RINGTONE:
            ring_file, alert_file, dur = await generate_ringtone(
                audio_prompt=effective_prompt,
                bpm=manifest.slots.ringtone.bpm or 105,
                output_dir=tdir,
                api_key=api_key,
            )
            manifest.slots.ringtone.source = SlotSource.AI
            manifest.slots.ringtone.audio_prompt = effective_prompt
            manifest.slots.ringtone.duration_sec = dur
            manifest.slots.ringtone.ringtone_filename = ring_file
            manifest.slots.ringtone.ringtone_url = self.asset_url(theme_id, ring_file)
            manifest.slots.ringtone.alert_tone_filename = alert_file
            manifest.slots.ringtone.alert_tone_url = self.asset_url(theme_id, alert_file)

        manifest = ThemeManifest.model_validate(manifest.model_dump())
        self.save_manifest(manifest)
        return manifest

    async def replace_slot_with_upload(
        self,
        theme_id: str,
        slot_name: SlotName,
        file_bytes: bytes,
        filename: str,
        trim_start_sec: float = 0.0,
        trim_duration_sec: Optional[float] = None,
    ) -> ThemeManifest:
        manifest = self.load_manifest(theme_id)
        if manifest is None:
            raise KeyError(f"Theme not found: {theme_id}")
        tdir = self.theme_dir(theme_id)

        if slot_name == SlotName.LOCK_SCREEN:
            contrast = process_uploaded_wallpaper(
                file_bytes, tdir / "lock_screen.png", manifest.device_width, manifest.device_height
            )
            manifest.slots.lock_screen.source = SlotSource.USER_UPLOAD
            manifest.slots.lock_screen.clock_contrast = contrast
            manifest.slots.lock_screen.filename = "lock_screen.png"
            manifest.slots.lock_screen.asset_url = self.asset_url(theme_id, "lock_screen.png")

        elif slot_name == SlotName.HOME_SCREEN:
            contrast = process_uploaded_wallpaper(
                file_bytes, tdir / "home_screen.png", manifest.device_width, manifest.device_height
            )
            manifest.slots.home_screen.source = SlotSource.USER_UPLOAD
            manifest.slots.home_screen.clock_contrast = contrast
            manifest.slots.home_screen.filename = "home_screen.png"
            manifest.slots.home_screen.asset_url = self.asset_url(theme_id, "home_screen.png")

        elif slot_name == SlotName.ICON_PACK:
            apps = select_catalog_apps([i.app_id for i in manifest.slots.icon_pack.icons] or None)
            entries, sheet_filename = await generate_icon_pack(
                apps=apps,
                style_prompt="User uploaded icon texture",
                palette=manifest.palette,
                output_dir=tdir,
                user_icon_texture_bytes=file_bytes,
            )
            for icon in entries:
                if icon.filename:
                    icon.asset_url = self.asset_url(theme_id, icon.filename)
            manifest.slots.icon_pack.source = SlotSource.USER_UPLOAD
            manifest.slots.icon_pack.sprite_sheet_url = self.asset_url(theme_id, sheet_filename)
            manifest.slots.icon_pack.icons = entries
            (tdir / "theme_icons.mobileconfig").write_bytes(build_mobileconfig_profile(manifest, tdir))

        elif slot_name == SlotName.RINGTONE:
            ring_file, alert_file, dur = process_uploaded_audio(
                audio_bytes=file_bytes,
                original_filename=filename,
                output_dir=tdir,
                trim_start_sec=trim_start_sec,
                trim_duration_sec=trim_duration_sec,
            )
            manifest.slots.ringtone.source = SlotSource.USER_UPLOAD
            manifest.slots.ringtone.duration_sec = dur
            manifest.slots.ringtone.ringtone_filename = ring_file
            manifest.slots.ringtone.ringtone_url = self.asset_url(theme_id, ring_file)
            manifest.slots.ringtone.alert_tone_filename = alert_file
            manifest.slots.ringtone.alert_tone_url = self.asset_url(theme_id, alert_file)

        manifest.contains_user_media = True
        manifest.is_shareable = False
        manifest = ThemeManifest.model_validate(manifest.model_dump())
        self.save_manifest(manifest)
        return manifest
