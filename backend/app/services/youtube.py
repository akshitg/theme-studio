from __future__ import annotations

import logging
import httpx

from app.config import settings
from app.models import ReferenceLink

logger = logging.getLogger(__name__)

YOUTUBE_SEARCH_URL = "https://www.googleapis.com/youtube/v3/search"


async def search_youtube_inspiration(prompt: str, max_results: int = 3) -> list[ReferenceLink]:
    """Fetch public YouTube video metadata for mood/aesthetic inspiration only.

    Never downloads or rips video/audio streams. Returned titles, descriptions,
    and URLs are used purely as stylistic context for Gemini to design original
    wallpapers, icons, and Lyria audio.
    """
    if not settings.youtube_api_key.strip() or not prompt.strip():
        return []

    params = {
        "part": "snippet",
        "q": f"{prompt} aesthetic soundtrack ambience",
        "type": "video",
        "maxResults": max_results,
        "safeSearch": "strict",
        "key": settings.youtube_api_key.strip(),
    }

    try:
        async with httpx.AsyncClient(timeout=8.0) as client:
            resp = await client.get(YOUTUBE_SEARCH_URL, params=params)
            resp.raise_for_status()
            payload = resp.json()
    except Exception as exc:
        logger.warning("YouTube reference lookup skipped: %s", exc)
        return []

    refs: list[ReferenceLink] = []
    for item in payload.get("items", []):
        video_id = item.get("id", {}).get("videoId")
        snippet = item.get("snippet", {})
        if not video_id:
            continue
        refs.append(
            ReferenceLink(
                provider="youtube",
                title=snippet.get("title", "YouTube Reference"),
                url=f"https://www.youtube.com/watch?v={video_id}",
                summary=(snippet.get("description") or "")[:200],
            )
        )
    return refs
