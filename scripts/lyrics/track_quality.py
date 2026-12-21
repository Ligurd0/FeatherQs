#!/usr/bin/env python3
import json
import re
import sqlite3
import sys
import urllib.parse
from pathlib import Path

MORNYE_DB_PATH = Path.home() / ".local" / "share" / "com.zarz.mornye" / "local_library.db"


def _norm_text(s: str) -> str:
    return re.sub(r"\s+", " ", (s or "").strip().lower())


def _format_quality(fmt, bit_depth, sample_rate, bitrate) -> str:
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


def _decode_local_url(raw_url: str):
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


def _probe_file_quality(path: Path) -> str:
    if not path.is_file():
        return ""
    try:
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

        return _format_quality(codec, bit_depth, sample_rate, bitrate)
    except Exception:
        return ""


def _lookup_db_by_path(conn: sqlite3.Connection, path: Path) -> str:
    try:
        row = conn.execute(
            """
            SELECT format, bit_depth, sample_rate, bitrate
            FROM library
            WHERE file_path = ?
            LIMIT 1
            """,
            (str(path),),
        ).fetchone()
        if not row:
            return ""
        return _format_quality(*row)
    except Exception:
        return ""


def _lookup_db_by_meta(conn: sqlite3.Connection, title: str, artist: str, album: str):
    t_low = (title or "").strip().lower()
    a_low = (artist or "").strip().lower()
    alb_low = (album or "").strip().lower()
    t_norm = _norm_text(title)
    a_norm = _norm_text(artist)
    if not t_low or not a_low:
        return "", ""
    try:
        row = conn.execute(
            """
            SELECT format, bit_depth, sample_rate, bitrate, file_path
            FROM library
            WHERE (LOWER(track_name) = ? AND LOWER(artist_name) = ?)
               OR (track_name_norm = ? AND artist_name_norm = ?)
            ORDER BY (LOWER(album_name) = ?) DESC
            LIMIT 1
            """,
            (t_low, a_low, t_norm, a_norm, alb_low),
        ).fetchone()
        if not row:
            return "", ""
        fmt, bit_depth, sample_rate, bitrate, file_path = row
        return _format_quality(fmt, bit_depth, sample_rate, bitrate), (file_path or "")
    except Exception:
        return "", ""


def _emit(quality: str) -> None:
    print(json.dumps({"quality": quality or ""}, ensure_ascii=False, separators=(",", ":")), flush=True)


def main():
    title = sys.argv[1].strip() if len(sys.argv) > 1 else ""
    artist = sys.argv[2].strip() if len(sys.argv) > 2 else ""
    album = sys.argv[3].strip() if len(sys.argv) > 3 else ""
    raw_url = sys.argv[4].strip() if len(sys.argv) > 4 else ""

    local_path = _decode_local_url(raw_url)
    conn = None
    try:
        if MORNYE_DB_PATH.is_file():
            uri = f"file:{urllib.parse.quote(str(MORNYE_DB_PATH))}?mode=ro"
            conn = sqlite3.connect(uri, uri=True, timeout=0.2)

        # 1. Direct local file URL (any MPRIS player exposing xesam:url)
        if local_path is not None and local_path.is_file():
            if conn is not None:
                q = _lookup_db_by_path(conn, local_path)
                if q:
                    _emit(q)
                    return
            _emit(_probe_file_quality(local_path))
            return

        # 2. Mornye local library lookup by track/artist (with optional album tie-break)
        if conn is not None and title and artist:
            q, file_path = _lookup_db_by_meta(conn, title, artist, album)
            if q:
                _emit(q)
                return
            if file_path:
                _emit(_probe_file_quality(Path(file_path)))
                return
    except Exception:
        pass
    finally:
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass

    _emit("")


if __name__ == "__main__":
    main()
