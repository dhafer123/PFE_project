import re
from urllib.parse import parse_qs, urlparse

import requests as http_client
from django.conf import settings


_VIDEO_ID_RE = re.compile(r"^[A-Za-z0-9_-]{11}$")


class YouTubeLookupError(RuntimeError):
    """Raised when SerpApi returns an error or invalid payload."""


class YouTubeLookupConfigurationError(YouTubeLookupError):
    """Raised when SerpApi credentials are missing."""


def extract_youtube_video_id(link, fallback=None):
    """Extract a normalized YouTube video id from URL-like values."""
    fallback_value = str(fallback or "").strip()
    if _VIDEO_ID_RE.match(fallback_value):
        return fallback_value

    source = str(link or "").strip()
    if not source:
        return None

    try:
        parsed = urlparse(source)
    except Exception:
        parsed = None

    candidate = None
    if parsed is not None and parsed.netloc:
        host = parsed.netloc.lower()
        path = parsed.path or ""

        if "youtu.be" in host:
            candidate = path.strip("/").split("/")[0]
        elif "youtube.com" in host:
            query = parse_qs(parsed.query)
            if query.get("v"):
                candidate = query["v"][0]
            elif path.startswith("/embed/") or path.startswith("/shorts/"):
                parts = [p for p in path.split("/") if p]
                if len(parts) >= 2:
                    candidate = parts[1]

    if not candidate:
        match = re.search(
            r"(?:v=|/embed/|/shorts/|youtu\.be/)([A-Za-z0-9_-]{11})",
            source,
        )
        if match:
            candidate = match.group(1)

    return candidate if candidate and _VIDEO_ID_RE.match(candidate) else None


class SerpApiYouTubeService:
    """Thin SerpApi wrapper for YouTube search and video detail retrieval."""

    BASE_URL = "https://serpapi.com/search"

    def __init__(self, api_key=None, timeout_seconds=15):
        configured_key = api_key or getattr(settings, "SERPAPI_API_KEY", "")
        self.api_key = str(configured_key or "").strip()
        self.timeout_seconds = int(timeout_seconds)
        self._embed_check_cache = {}

        if not self.api_key:
            raise YouTubeLookupConfigurationError(
                "SERPAPI_API_KEY is not configured in Django settings."
            )

    def search_videos(self, query, limit=5, validate_embed=False, candidate_pool=10):
        cleaned_query = str(query or "").strip()
        if not cleaned_query:
            raise ValueError("query is required.")

        safe_limit = max(1, min(int(limit), 10))
        safe_pool = max(safe_limit, min(int(candidate_pool), 20))
        payload = self._fetch_json(
            {
                "engine": "youtube",
                "search_query": cleaned_query,
            }
        )

        rows = payload.get("video_results") or []
        results = []

        for row in rows[:safe_pool]:
            if not isinstance(row, dict):
                continue

            video_id = extract_youtube_video_id(
                row.get("link"),
                row.get("video_id") or row.get("id"),
            )
            if not video_id:
                continue

            channel = row.get("channel") if isinstance(row.get("channel"), dict) else {}
            item = {
                "video_id": video_id,
                "title": row.get("title"),
                "link": row.get("link") or f"https://www.youtube.com/watch?v={video_id}",
                "thumbnail": row.get("thumbnail"),
                "channel_name": channel.get("name"),
                "channel_link": channel.get("link"),
                "views": row.get("views"),
                "published": row.get("published_date"),
                "length": row.get("length"),
                "snippet": row.get("description"),
            }

            if validate_embed:
                is_embeddable = self._is_video_embeddable(video_id)
                item["is_embeddable"] = is_embeddable
                if not is_embeddable:
                    continue

            results.append(item)

            if len(results) >= safe_limit:
                break

        return results

    def _is_video_embeddable(self, video_id):
        normalized_id = extract_youtube_video_id(None, video_id)
        if not normalized_id:
            return False

        if normalized_id in self._embed_check_cache:
            return self._embed_check_cache[normalized_id]

        oembed_url = (
            "https://www.youtube.com/oembed"
            f"?url=https://www.youtube.com/watch?v={normalized_id}&format=json"
        )

        try:
            response = http_client.get(oembed_url, timeout=self.timeout_seconds)
            is_embeddable = response.status_code == 200
        except http_client.RequestException:
            is_embeddable = False

        self._embed_check_cache[normalized_id] = is_embeddable
        return is_embeddable

    def get_video_details(self, video_id):
        normalized_id = extract_youtube_video_id(None, video_id)
        if not normalized_id:
            raise ValueError("video_id must be a valid YouTube video id.")

        payload = self._fetch_json(
            {
                "engine": "youtube_video",
                "v": normalized_id,
            }
        )

        channel = payload.get("channel") if isinstance(payload.get("channel"), dict) else {}

        return {
            "video_id": normalized_id,
            "title": payload.get("title"),
            "description": payload.get("description"),
            "thumbnail": payload.get("thumbnail"),
            "channel_name": channel.get("name"),
            "channel_link": channel.get("link"),
            "views": payload.get("views"),
            "likes": payload.get("likes"),
            "published": payload.get("published_date"),
            "chapters": payload.get("chapters") or [],
            "related_videos": payload.get("related_videos") or [],
            "transcript": payload.get("transcript") or [],
        }

    def _fetch_json(self, params):
        full_params = {**params, "api_key": self.api_key}

        try:
            response = http_client.get(
                self.BASE_URL,
                params=full_params,
                timeout=self.timeout_seconds,
            )
            response.raise_for_status()
        except http_client.RequestException as exc:
            raise YouTubeLookupError(f"SerpApi request failed: {exc}") from exc

        try:
            payload = response.json()
        except ValueError as exc:
            raise YouTubeLookupError("SerpApi returned a non-JSON response.") from exc

        if isinstance(payload, dict) and payload.get("error"):
            raise YouTubeLookupError(str(payload.get("error")))

        if not isinstance(payload, dict):
            raise YouTubeLookupError("SerpApi payload format is invalid.")

        return payload
