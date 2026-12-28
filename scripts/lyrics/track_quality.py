#!/usr/bin/env python3
import json
import sys
from pathlib import Path

from mornye_lookup import (
    decode_local_url,
    format_quality as _format_quality,
    lookup_mornye_by_path,
    lookup_mornye_track_quality,
    probe_file_quality as _probe_file_quality,
)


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
