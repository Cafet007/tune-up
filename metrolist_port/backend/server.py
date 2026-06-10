"""
Metrolist backend — resolves YouTube video IDs to playable audio stream URLs.

Uses yt-dlp under the hood. The returned URL is already deciphered and has
n-transform applied, so the iOS client can stream it via AVPlayer with proper
HTTP Range requests and full background-audio support.

Endpoints
---------
GET  /healthz              → liveness probe
POST /resolve {videoId}    → {streamUrl, mimeType, bitrate, durationSec, ...}
"""

from __future__ import annotations

import time
from typing import Any, Dict, Optional, Tuple

import yt_dlp
from fastapi import FastAPI, HTTPException
from pydantic import BaseModel

app = FastAPI(title="Metrolist Backend", version="0.1.0")

# Five-minute in-memory cache. yt-dlp re-resolves each call otherwise, which
# both wastes bandwidth and increases the chance of YouTube rate-limiting us.
_CACHE: dict[str, tuple[float, dict[str, Any]]] = {}
_CACHE_TTL_SECONDS = 300

# Skip a bunch of yt-dlp work we don't need — we just want the audio URL.
_YDL_OPTS: dict[str, Any] = {
    "quiet": True,
    "no_warnings": True,
    "skip_download": True,
    "noplaylist": True,
    # Prefer audio-only m4a/mp4 because AVPlayer plays those reliably.
    "format": "bestaudio[ext=m4a]/bestaudio[ext=mp4]/bestaudio",
    "extractor_args": {"youtube": {"player_client": ["web", "ios", "android"]}},
}


class ResolveRequest(BaseModel):
    videoId: str


class ResolveResponse(BaseModel):
    videoId: str
    streamUrl: str
    mimeType: Optional[str] = None
    bitrateKbps: Optional[int] = None
    durationSec: Optional[int] = None
    title: Optional[str] = None
    author: Optional[str] = None
    thumbnailUrl: Optional[str] = None
    sourceClient: str
    expiresAt: int  # unix seconds; client should re-resolve after this


@app.get("/healthz")
def healthz() -> dict[str, str]:
    return {"status": "ok"}


@app.post("/resolve", response_model=ResolveResponse)
def resolve(req: ResolveRequest) -> ResolveResponse:
    video_id = req.videoId.strip()
    if not video_id:
        raise HTTPException(status_code=400, detail="Missing videoId")

    cached = _cache_get(video_id)
    if cached is not None:
        return ResolveResponse(**cached)

    try:
        with yt_dlp.YoutubeDL(_YDL_OPTS) as ydl:
            info = ydl.extract_info(
                f"https://www.youtube.com/watch?v={video_id}",
                download=False,
            )
    except yt_dlp.utils.DownloadError as exc:
        # Surface the specific yt-dlp message — usually region/cipher/age info.
        raise HTTPException(status_code=502, detail=f"yt-dlp: {exc}") from exc

    stream_url = info.get("url")
    if not stream_url:
        raise HTTPException(status_code=502, detail="yt-dlp returned no URL")

    payload: dict[str, Any] = {
        "videoId": video_id,
        "streamUrl": stream_url,
        "mimeType": _mime_for(info),
        "bitrateKbps": int(info["abr"]) if info.get("abr") else None,
        "durationSec": int(info["duration"]) if info.get("duration") else None,
        "title": info.get("title"),
        "author": info.get("uploader") or info.get("channel"),
        "thumbnailUrl": _best_thumbnail(info),
        "sourceClient": info.get("__yt_dlp_client", "yt-dlp"),
        "expiresAt": int(time.time()) + _CACHE_TTL_SECONDS,
    }

    _cache_set(video_id, payload)
    return ResolveResponse(**payload)


# ----------------------------------------------------------------- helpers

def _mime_for(info: dict[str, Any]) -> str | None:
    ext = info.get("ext")
    if ext == "m4a" or ext == "mp4":
        codec = info.get("acodec") or "mp4a.40.2"
        return f'audio/mp4; codecs="{codec}"'
    if ext == "webm":
        return 'audio/webm; codecs="opus"'
    if ext:
        return f"audio/{ext}"
    return None


def _best_thumbnail(info: dict[str, Any]) -> str | None:
    thumbs = info.get("thumbnails") or []
    if not thumbs:
        return info.get("thumbnail")
    # Prefer the largest pre-rendered thumbnail.
    best = max(thumbs, key=lambda t: (t.get("width") or 0) * (t.get("height") or 0))
    return best.get("url")


def _cache_get(video_id: str) -> dict[str, Any] | None:
    entry = _CACHE.get(video_id)
    if entry is None:
        return None
    expires_at, payload = entry
    if expires_at < time.time():
        _CACHE.pop(video_id, None)
        return None
    return payload


def _cache_set(video_id: str, payload: dict[str, Any]) -> None:
    _CACHE[video_id] = (time.time() + _CACHE_TTL_SECONDS, payload)
