from __future__ import annotations

import json
from pathlib import Path
from typing import Optional

from fastapi import BackgroundTasks, FastAPI, File, Form, Header, HTTPException, Request, UploadFile
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import FileResponse, Response, StreamingResponse

from app.catalog import DEFAULT_APP_CATALOG
from app.config import settings
from app.models import CatalogApp, RegenerateSlotRequest, SlotName, ThemeManifest, ThemeStatus
from app.services.credits import (
    AccountQuota,
    CreditLedger,
    RedeemCreditsRequest,
    verify_gemini_api_key,
)
from app.services.orchestrator import ThemeOrchestrator, UploadedMediaBundle


WEB_DIR = Path(__file__).resolve().parent / "web"


def create_app(storage_dir: Optional[Path] = None, base_url: Optional[str] = None) -> FastAPI:
    app = FastAPI(
        title="Theme Studio API",
        version="1.2.0",
        description=(
            "Hybrid AI + User-Upload iOS Theme Engine with Managed Credits, BYOK "
            "(Bring Your Own Gemini API Key), and built-in iPhone PWA frontend."
        ),
    )

    app.add_middleware(
        CORSMiddleware,
        allow_origins=["*"],
        allow_methods=["*"],
        allow_headers=["*"],
    )

    orchestrator = ThemeOrchestrator(storage_dir=storage_dir, base_url=base_url)
    ledger = CreditLedger(orchestrator.storage_dir / "_credits.json")
    app.state.orchestrator = orchestrator
    app.state.ledger = ledger

    def _effective_origin(request: Request) -> str:
        if base_url:
            return base_url.rstrip("/")
        proto = request.headers.get("x-forwarded-proto") or request.url.scheme
        host = request.headers.get("x-forwarded-host") or request.headers.get("host") or request.url.netloc
        return f"{proto}://{host}".rstrip("/")

    def _localize_urls(manifest: ThemeManifest, request: Request) -> ThemeManifest:
        """Rewrite stored asset/profile URLs to match the caller's HTTPS host (Cloud Run, LAN, etc.)."""
        origin = _effective_origin(request)
        tid = manifest.theme_id
        if manifest.slots.lock_screen.filename:
            manifest.slots.lock_screen.asset_url = f"{origin}/api/v1/themes/{tid}/assets/{manifest.slots.lock_screen.filename}"
        if manifest.slots.home_screen.filename:
            manifest.slots.home_screen.asset_url = f"{origin}/api/v1/themes/{tid}/assets/{manifest.slots.home_screen.filename}"
        if manifest.slots.icon_pack.sprite_sheet_url:
            manifest.slots.icon_pack.sprite_sheet_url = f"{origin}/api/v1/themes/{tid}/assets/icon_pack_sheet.png"
        if manifest.slots.icon_pack.profile_url:
            manifest.slots.icon_pack.profile_url = f"{origin}/api/v1/themes/{tid}/profile.mobileconfig"
        for icon in manifest.slots.icon_pack.icons:
            if icon.filename:
                icon.asset_url = f"{origin}/api/v1/themes/{tid}/assets/{icon.filename}"
        if manifest.slots.ringtone.ringtone_filename:
            manifest.slots.ringtone.ringtone_url = f"{origin}/api/v1/themes/{tid}/assets/{manifest.slots.ringtone.ringtone_filename}"
        if manifest.slots.ringtone.alert_tone_filename:
            manifest.slots.ringtone.alert_tone_url = f"{origin}/api/v1/themes/{tid}/assets/{manifest.slots.ringtone.alert_tone_filename}"
        return manifest

    async def _read_bounded(upload: Optional[UploadFile]) -> Optional[bytes]:
        if upload is None:
            return None
        data = await upload.read()
        max_bytes = settings.max_upload_mb * 1024 * 1024
        if len(data) > max_bytes:
            raise HTTPException(status_code=413, detail=f"Uploaded file exceeds {settings.max_upload_mb} MB limit")
        return data if data else None

    def _clean_byok_key(raw: Optional[str]) -> Optional[str]:
        if raw and raw.strip():
            return raw.strip()
        return None

    def _clean_user_id(raw: Optional[str]) -> str:
        return (raw or "anonymous").strip()[:128] or "anonymous"

    @app.get("/", include_in_schema=False)
    async def pwa_index() -> FileResponse:
        return FileResponse(WEB_DIR / "index.html", media_type="text/html")

    @app.get("/manifest.webmanifest", include_in_schema=False)
    async def pwa_manifest() -> FileResponse:
        return FileResponse(WEB_DIR / "manifest.webmanifest", media_type="application/manifest+json")

    @app.get("/sw.js", include_in_schema=False)
    async def pwa_sw() -> FileResponse:
        return FileResponse(WEB_DIR / "sw.js", media_type="application/javascript")

    @app.get("/apple-touch-icon.png", include_in_schema=False)
    async def pwa_icon() -> FileResponse:
        return FileResponse(WEB_DIR / "apple-touch-icon.png", media_type="image/png")

    @app.get("/health")
    async def health() -> dict:
        return {
            "status": "ok",
            "ai_mode": "gemini_live" if settings.ai_enabled else "local_demo",
            "billing_modes": ["managed", "byok", "upload_free"],
            "pwa_enabled": (WEB_DIR / "index.html").is_file(),
            "models": {
                "text": settings.gemini_text_model,
                "image": settings.gemini_image_model,
                "audio": settings.gemini_audio_model,
            },
        }

    @app.get("/api/v1/apps/catalog", response_model=list[CatalogApp])
    async def get_app_catalog() -> list[CatalogApp]:
        return DEFAULT_APP_CATALOG

    @app.get("/api/v1/account/quota", response_model=AccountQuota)
    async def get_account_quota(
        x_user_id: Optional[str] = Header(default=None, alias="X-User-ID"),
        x_gemini_api_key: Optional[str] = Header(default=None, alias="X-Gemini-API-Key"),
    ) -> AccountQuota:
        user_id = _clean_user_id(x_user_id)
        byok_key = _clean_byok_key(x_gemini_api_key)
        balance = ledger.get_balance(user_id)
        active_mode = "byok" if byok_key else ("managed" if settings.ai_enabled else "local_demo")
        return AccountQuota(
            user_id=user_id,
            credits_remaining=balance,
            active_mode=active_mode,
            byok_configured=byok_key is not None,
        )

    @app.post("/api/v1/account/verify-key")
    async def verify_byok_key(
        x_gemini_api_key: Optional[str] = Header(default=None, alias="X-Gemini-API-Key"),
    ) -> dict:
        byok_key = _clean_byok_key(x_gemini_api_key)
        if not byok_key:
            raise HTTPException(status_code=400, detail="Missing X-Gemini-API-Key header")
        valid, message = await verify_gemini_api_key(byok_key)
        return {"valid": valid, "message": message}

    @app.post("/api/v1/account/credits/redeem")
    async def redeem_credits(
        body: RedeemCreditsRequest,
        x_user_id: Optional[str] = Header(default=None, alias="X-User-ID"),
    ) -> dict:
        user_id = _clean_user_id(x_user_id)
        try:
            added, new_balance = ledger.redeem_pack(user_id, body.product_id, body.transaction_id)
        except ValueError as exc:
            raise HTTPException(status_code=400, detail=str(exc))
        return {
            "user_id": user_id,
            "credits_added": added,
            "credits_remaining": new_balance,
        }

    @app.get("/api/v1/themes", response_model=list[ThemeManifest])
    async def list_themes() -> list[ThemeManifest]:
        return orchestrator.list_manifests()

    @app.post("/api/v1/themes", response_model=ThemeManifest)
    async def create_theme(
        request: Request,
        background_tasks: BackgroundTasks,
        prompt: Optional[str] = Form(default=None),
        device_width: int = Form(default=1290),
        device_height: int = Form(default=2796),
        app_ids: Optional[str] = Form(default=None, description="Comma-separated iOS bundle IDs"),
        use_search_grounding: bool = Form(default=True),
        use_youtube_inspiration: bool = Form(default=True),
        audio_trim_start: float = Form(default=0.0),
        audio_trim_duration: Optional[float] = Form(default=None),
        sync: bool = Form(default=True, description="Wait for completion; set false to stream via /events"),
        lock_screen_file: Optional[UploadFile] = File(default=None),
        home_screen_file: Optional[UploadFile] = File(default=None),
        icon_texture_file: Optional[UploadFile] = File(default=None),
        audio_file: Optional[UploadFile] = File(default=None),
        x_user_id: Optional[str] = Header(default=None, alias="X-User-ID"),
        x_gemini_api_key: Optional[str] = Header(default=None, alias="X-Gemini-API-Key"),
    ) -> ThemeManifest:
        user_id = _clean_user_id(x_user_id)
        byok_key = _clean_byok_key(x_gemini_api_key)

        # Also allow JSON callers for pure prompt requests.
        if request.headers.get("content-type", "").startswith("application/json"):
            body = await request.json()
            prompt = body.get("prompt", prompt)
            device_width = int(body.get("device_width", device_width))
            device_height = int(body.get("device_height", device_height))
            raw_ids = body.get("app_ids")
            parsed_app_ids = raw_ids if isinstance(raw_ids, list) else None
            use_search_grounding = bool(body.get("use_search_grounding", True))
            use_youtube_inspiration = bool(body.get("use_youtube_inspiration", True))
            sync = bool(body.get("sync", True))
            uploaded = UploadedMediaBundle()
        else:
            parsed_app_ids = [s.strip() for s in app_ids.split(",") if s.strip()] if app_ids else None
            uploaded = UploadedMediaBundle(
                lock_screen_bytes=await _read_bounded(lock_screen_file),
                home_screen_bytes=await _read_bounded(home_screen_file),
                icon_texture_bytes=await _read_bounded(icon_texture_file),
                audio_bytes=await _read_bounded(audio_file),
                audio_filename=(audio_file.filename if audio_file and audio_file.filename else "upload.m4a"),
                audio_trim_start=audio_trim_start,
                audio_trim_duration=audio_trim_duration,
            )

        clean_prompt = prompt.strip() if prompt else None
        if not clean_prompt and not uploaded.has_any:
            raise HTTPException(
                status_code=400,
                detail="Provide a text prompt, at least one uploaded media file, or both.",
            )

        # Hybrid Billing Decision:
        # 1. Pure upload-only personal theme (no prompt, user provided lock screen + audio) -> free (0 credits)
        # 2. User supplied their own X-Gemini-API-Key (BYOK) -> free on our ledger (uses user's Google AI Studio quota)
        # 3. Managed AI generation -> costs 1 credit from the user's starter/StoreKit balance
        is_upload_free = (
            not clean_prompt
            and uploaded.lock_screen_bytes is not None
            and uploaded.audio_bytes is not None
        )
        deducted_credit = False

        if is_upload_free:
            billing_mode = "upload_free"
        elif byok_key is not None:
            billing_mode = "byok"
        else:
            billing_mode = "managed"
            allowed, remaining = ledger.consume(user_id, amount=1)
            if not allowed:
                raise HTTPException(
                    status_code=402,
                    detail={
                        "code": "INSUFFICIENT_CREDITS",
                        "credits_remaining": remaining,
                        "message": "Out of managed AI credits. Top up via StoreKit or add your own Gemini API key in Settings.",
                    },
                )
            deducted_credit = True

        manifest = orchestrator.create_initial_manifest(
            prompt=clean_prompt,
            uploaded=uploaded,
            device_width=device_width,
            device_height=device_height,
            billing_mode=billing_mode,
        )

        async def _run_build() -> ThemeManifest:
            result = await orchestrator.build_theme(
                manifest=manifest,
                uploaded=uploaded,
                app_ids=parsed_app_ids,
                use_search_grounding=use_search_grounding,
                use_youtube_inspiration=use_youtube_inspiration,
                api_key=byok_key,
            )
            if deducted_credit and result.status == ThemeStatus.FAILED:
                ledger.refund(user_id, amount=1)
            return result

        if sync:
            built = await _run_build()
            return _localize_urls(built, request)

        background_tasks.add_task(_run_build)
        return _localize_urls(manifest, request)

    @app.get("/api/v1/themes/{theme_id}", response_model=ThemeManifest)
    async def get_theme(theme_id: str, request: Request) -> ThemeManifest:
        manifest = orchestrator.load_manifest(theme_id)
        if manifest is None:
            raise HTTPException(status_code=404, detail="Theme not found")
        return _localize_urls(manifest, request)

    @app.get("/api/v1/themes/{theme_id}/events")
    async def stream_theme_events(theme_id: str) -> StreamingResponse:
        if orchestrator.load_manifest(theme_id) is None:
            raise HTTPException(status_code=404, detail="Theme not found")

        async def event_generator():
            async for item in orchestrator.subscribe(theme_id):
                yield f"event: {item['event']}\ndata: {json.dumps(item['data'])}\n\n"

        return StreamingResponse(event_generator(), media_type="text/event-stream")

    @app.post("/api/v1/themes/{theme_id}/slots/{slot_name}/regenerate", response_model=ThemeManifest)
    async def regenerate_slot(
        theme_id: str,
        slot_name: SlotName,
        request: Request,
        body: Optional[RegenerateSlotRequest] = None,
        x_user_id: Optional[str] = Header(default=None, alias="X-User-ID"),
        x_gemini_api_key: Optional[str] = Header(default=None, alias="X-Gemini-API-Key"),
    ) -> ThemeManifest:
        user_id = _clean_user_id(x_user_id)
        byok_key = _clean_byok_key(x_gemini_api_key)

        if byok_key is None:
            allowed, remaining = ledger.consume(user_id, amount=1)
            if not allowed:
                raise HTTPException(
                    status_code=402,
                    detail={
                        "code": "INSUFFICIENT_CREDITS",
                        "credits_remaining": remaining,
                        "message": "Out of managed AI credits. Top up via StoreKit or add your own Gemini API key in Settings.",
                    },
                )

        try:
            updated = await orchestrator.regenerate_slot(
                theme_id=theme_id,
                slot_name=slot_name,
                prompt_override=body.prompt_override if body else None,
                api_key=byok_key,
            )
            return _localize_urls(updated, request)
        except KeyError:
            if byok_key is None:
                ledger.refund(user_id, amount=1)
            raise HTTPException(status_code=404, detail="Theme not found")
        except Exception:
            if byok_key is None:
                ledger.refund(user_id, amount=1)
            raise

    @app.put("/api/v1/themes/{theme_id}/slots/{slot_name}/upload", response_model=ThemeManifest)
    async def upload_slot_override(
        theme_id: str,
        slot_name: SlotName,
        request: Request,
        file: UploadFile = File(...),
        audio_trim_start: float = Form(default=0.0),
        audio_trim_duration: Optional[float] = Form(default=None),
    ) -> ThemeManifest:
        data = await _read_bounded(file)
        if not data:
            raise HTTPException(status_code=400, detail="Empty upload")
        try:
            updated = await orchestrator.replace_slot_with_upload(
                theme_id=theme_id,
                slot_name=slot_name,
                file_bytes=data,
                filename=file.filename or "upload",
                trim_start_sec=audio_trim_start,
                trim_duration_sec=audio_trim_duration,
            )
            return _localize_urls(updated, request)
        except KeyError:
            raise HTTPException(status_code=404, detail="Theme not found")

    @app.get("/api/v1/themes/{theme_id}/profile.mobileconfig")
    async def download_mobileconfig(theme_id: str) -> Response:
        path = orchestrator.theme_dir(theme_id) / "theme_icons.mobileconfig"
        if not path.is_file():
            raise HTTPException(status_code=404, detail="Icon profile not found")
        return Response(
            content=path.read_bytes(),
            media_type="application/x-apple-aspen-config",
            headers={"Content-Disposition": f'attachment; filename="{theme_id}_icons.mobileconfig"'},
        )

    @app.get("/api/v1/themes/{theme_id}/assets/{filename}")
    async def download_asset(theme_id: str, filename: str) -> FileResponse:
        safe_name = Path(filename).name
        path = orchestrator.theme_dir(theme_id) / safe_name
        if not path.is_file():
            raise HTTPException(status_code=404, detail="Asset not found")
        return FileResponse(path)

    return app


app = create_app()
