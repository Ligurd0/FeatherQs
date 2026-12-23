#!/usr/bin/env python3
import json
import sys
from pathlib import Path

from mornye_lookup import (
    decode_local_url,
    lookup_mornye_by_path,
    lookup_mornye_track_quality,
)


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


def _emit(quality: str) -> None:
    print(json.dumps({"quality": quality or ""}, ensure_ascii=False, separators=(",", ":")), flush=True)


def main():
    allow_mornye = True
    pos_args = []
    for arg in sys.argv[1:]:
        if arg == "--no-mornye":
            allow_mornye = False
        else:
            pos_args.append(arg)

    title = pos_args[0].strip() if len(pos_args) > 0 else ""
    artist = pos_args[1].strip() if len(pos_args) > 1 else ""
    album = pos_args[2].strip() if len(pos_args) > 2 else ""
    raw_url = pos_args[3].strip() if len(pos_args) > 3 else ""

    local_path = decode_local_url(raw_url)
    # 1. Direct local file URL (any MPRIS player exposing xesam:url)
    if local_path is not None and local_path.is_file():
        if allow_mornye:
            meta = lookup_mornye_by_path(local_path)
            if meta:
                q = _format_quality(*meta)
                if q:
                    _emit(q)
                    return
        _emit(_probe_file_quality(local_path))
        return

    # 2. Mornye lookup (local_library.db -> history.db -> app_state.db)
    if allow_mornye and title and artist:
        meta, file_path = lookup_mornye_track_quality(title, artist, album)
        if meta:
            q = _format_quality(*meta)
            if q:
                _emit(q)
                return
        if file_path:
            _emit(_probe_file_quality(Path(file_path)))
            return

    _emit("")


if __name__ == "__main__":
    main()
