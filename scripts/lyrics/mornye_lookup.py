#!/usr/bin/env python3
"""Shared, lazy, index-backed Mornye library/history/session lookup helpers."""
import re
import urllib.parse
from pathlib import Path

MORNYE_DIR = Path.home() / ".local" / "share" / "com.zarz.mornye"
MORNYE_LIBRARY_DB = MORNYE_DIR / "local_library.db"
MORNYE_HISTORY_DB = MORNYE_DIR / "history.db"
MORNYE_APP_STATE_DB = MORNYE_DIR / "app_state.db"

_WHITESPACE_RE = re.compile(r"\s+")


def norm_text(s: str) -> str:
    return _WHITESPACE_RE.sub(" ", (s or "").strip().lower())


def decode_local_url(raw_url: str) -> Path | None:
    u = (raw_url or "").strip()
    if not u:
        return None
    if u.startswith("file://"):
        parsed = urllib.parse.urlparse(u)
        path_str = urllib.parse.unquote(parsed.path or "")
        return Path(path_str) if path_str else None
    if u.startswith("/"):
        return Path(u)
    return None


def _open_ro(db_path: Path):
    if not db_path.is_file():
        return None
    import sqlite3

    uri = f"file:{urllib.parse.quote(str(db_path))}?mode=ro"
    return sqlite3.connect(uri, uri=True, timeout=0.2)


def _has_quality(fmt, bit_depth, sample_rate, bitrate) -> bool:
    return bool(fmt or bit_depth or sample_rate or bitrate)


def lookup_mornye_by_path(path: Path) -> tuple | None:
    path_str = str(path)
    if not path_str:
        return None

    conn = None
    try:
        conn = _open_ro(MORNYE_LIBRARY_DB)
        if conn is not None:
            row = conn.execute(
                """
                SELECT format, bit_depth, sample_rate, bitrate
                FROM library
                WHERE file_path = ?
                LIMIT 1
                """,
                (path_str,),
            ).fetchone()
            if row and _has_quality(*row):
                return row
    except Exception:
        pass
    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass

    conn = None
    try:
        conn = _open_ro(MORNYE_HISTORY_DB)
        if conn is not None:
            row = conn.execute(
                """
                SELECT h.format, h.bit_depth, h.sample_rate, h.bitrate
                FROM history_path_keys k
                JOIN history h ON h.id = k.item_id
                WHERE k.path_key = ?
                LIMIT 1
                """,
                (path_str,),
            ).fetchone()
            if not row:
                row = conn.execute(
                    """
                    SELECT h.format, h.bit_depth, h.sample_rate, h.bitrate
                    FROM history_path_keys k
                    JOIN history h ON h.id = k.item_id
                    WHERE k.path_key = ?
                    LIMIT 1
                    """,
                    (path_str.lower(),),
                ).fetchone()
            if row and _has_quality(*row):
                return row
    except Exception:
        pass
    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass

    return None


def _query_meta_rows(
    db_path: Path,
    table: str,
    norm_track_col: str,
    norm_artist_col: str,
    title: str,
    artist: str,
    album: str = "",
) -> list[tuple]:
    t_norm = norm_text(title)
    a_norm = norm_text(artist)
    if not t_norm or not a_norm:
        return []
    match_key = f"{t_norm}|{a_norm}"
    alb_low = (album or "").strip().lower()

    conn = None
    try:
        conn = _open_ro(db_path)
        if conn is None:
            return []
        rows = conn.execute(
            f"""
            SELECT format, bit_depth, sample_rate, bitrate, file_path
            FROM {table}
            WHERE match_key = ?
            ORDER BY (LOWER(album_name) = ?) DESC, has_lyrics DESC
            LIMIT 4
            """,
            (match_key, alb_low),
        ).fetchall()
        if rows:
            return rows
        return conn.execute(
            f"""
            SELECT format, bit_depth, sample_rate, bitrate, file_path
            FROM {table}
            WHERE {norm_track_col} = ? AND {norm_artist_col} = ?
            ORDER BY (LOWER(album_name) = ?) DESC, has_lyrics DESC
            LIMIT 4
            """,
            (t_norm, a_norm, alb_low),
        ).fetchall()
    except Exception:
        return []
    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass


def _lookup_app_state_path(title: str, artist: str, album: str = "") -> str:
    t_norm = norm_text(title)
    a_norm = norm_text(artist)
    if not t_norm or not a_norm:
        return ""
    alb_norm = norm_text(album)

    conn = None
    try:
        conn = _open_ro(MORNYE_APP_STATE_DB)
        if conn is None:
            return ""
        row = conn.execute(
            """
            SELECT current_index, media_json
            FROM playback_session
            ORDER BY id DESC
            LIMIT 1
            """
        ).fetchone()
        if not row or not row[1]:
            return ""
        import json

        current_index, media_json = row
        items = json.loads(media_json)
        if not isinstance(items, list) or not items:
            return ""

        # O(1) fast path: currently playing item
        if isinstance(current_index, int) and 0 <= current_index < len(items):
            cur_item = items[current_index]
            if (
                isinstance(cur_item, dict)
                and norm_text(cur_item.get("title") or "") == t_norm
                and norm_text(cur_item.get("artist") or "") == a_norm
            ):
                p = decode_local_url(cur_item.get("source") or "")
                if p is not None and p.is_file():
                    return str(p)

        fallback_path = ""
        for item in items:
            if not isinstance(item, dict):
                continue
            if (
                norm_text(item.get("title") or "") == t_norm
                and norm_text(item.get("artist") or "") == a_norm
            ):
                p = decode_local_url(item.get("source") or "")
                if p is None or not p.is_file():
                    continue
                if alb_norm and norm_text(item.get("album") or "") == alb_norm:
                    return str(p)
                if not fallback_path:
                    fallback_path = str(p)
        return fallback_path
    except Exception:
        return ""
    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass


def lookup_mornye_track_quality(
    title: str, artist: str, album: str = ""
) -> tuple[tuple | None, str]:
    fallback_path = ""
    for db_path, table, t_col, a_col in (
        (MORNYE_LIBRARY_DB, "library", "track_name_norm", "artist_name_norm"),
        (MORNYE_HISTORY_DB, "history", "sort_track", "sort_artist"),
    ):
        rows = _query_meta_rows(db_path, table, t_col, a_col, title, artist, album)
        for fmt, bit_depth, sample_rate, bitrate, file_path in rows:
            p = decode_local_url(file_path or "")
            existing = str(p) if (p is not None and p.is_file()) else ""
            if _has_quality(fmt, bit_depth, sample_rate, bitrate):
                return (fmt, bit_depth, sample_rate, bitrate), existing
            if existing and not fallback_path:
                fallback_path = existing

    if not fallback_path:
        fallback_path = _lookup_app_state_path(title, artist, album)
    return None, fallback_path


def format_quality(fmt, bit_depth, sample_rate, bitrate) -> str:
    parts = []
    if fmt:
        parts.append(str(fmt).upper())
    try:
        bd = int(bit_depth) if bit_depth is not None else 0
    except (TypeError, ValueError):
        bd = 0
    if bd > 0:
        parts.append(f"{bd}-bit")
    try:
        sr = float(sample_rate) if sample_rate is not None else 0.0
    except (TypeError, ValueError):
        sr = 0.0
    if sr > 0:
        parts.append(f"{sr / 1000.0:g} kHz")
    if bd == 0 and sr == 0:
        try:
            br = int(bitrate) if bitrate is not None else 0
        except (TypeError, ValueError):
            br = 0
        if br > 0:
            parts.append(f"{br} kbps")
    return " · ".join(parts)


def probe_file_quality(path: Path) -> str:
    if not path.is_file():
        return ""
    try:
        import json
        import subprocess

        proc = subprocess.run(
            [
                "ffprobe",
                "-v",
                "quiet",
                "-select_streams",
                "a:0",
                "-show_entries",
                "stream=codec_name,sample_rate,bits_per_raw_sample,bits_per_sample,bit_rate:format=format_name,bit_rate",
                "-of",
                "json",
                str(path),
            ],
            capture_output=True,
            text=True,
            timeout=1.5,
            check=False,
        )
        if proc.returncode != 0 or not proc.stdout:
            return ""
        data = json.loads(proc.stdout)
        streams = data.get("streams") or []
        stream = streams[0] if streams and isinstance(streams[0], dict) else {}
        fmt_info = data.get("format") if isinstance(data.get("format"), dict) else {}

        codec = stream.get("codec_name") or ""
        if not codec:
            fmt_name = str(fmt_info.get("format_name") or "")
            codec = fmt_name.split(",")[0].strip()

        bit_depth = stream.get("bits_per_raw_sample") or stream.get("bits_per_sample") or 0
        sample_rate = stream.get("sample_rate") or 0

        raw_br = stream.get("bit_rate") or fmt_info.get("bit_rate") or 0
        try:
            bitrate = int(raw_br) // 1000
        except (TypeError, ValueError):
            bitrate = 0

        return format_quality(codec, bit_depth, sample_rate, bitrate)
    except Exception:
        return ""


def lookup_mornye_file_path(title: str, artist: str, album: str = "") -> str:
    for db_path, table, t_col, a_col in (
        (MORNYE_LIBRARY_DB, "library", "track_name_norm", "artist_name_norm"),
        (MORNYE_HISTORY_DB, "history", "sort_track", "sort_artist"),
    ):
        rows = _query_meta_rows(db_path, table, t_col, a_col, title, artist, album)
        for _fmt, _bd, _sr, _br, file_path in rows:
            p = decode_local_url(file_path or "")
            if p is not None and p.is_file():
                return str(p)
    return _lookup_app_state_path(title, artist, album)
