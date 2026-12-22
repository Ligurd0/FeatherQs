#!/usr/bin/env python3
"""
Unified wallpaper cache manager for end4-pC Quickshell.

Manages ~/.cache/quickshell/wallpaper_cache/:
  - thumbs/   480px live wallpaper picker thumbnails (LRU 128)
  - frames/   full-res frame-0 JPEG for live wallpapers (LRU 48)
  - blur/     pre-baked widget blur & 12-sample live avg base (LRU 64)
  - themes/   matugen + Material You generated preset bundles (LRU 32)
  - grids.json persisted 32x18 local RGB grids (managed by WallpaperColorSampler.qml)
"""

import argparse
import base64
import gzip
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import time
import tomllib
from pathlib import Path

CACHE_ROOT = Path(os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache")) / "quickshell" / "wallpaper_cache"
LEGACY_MPVPAPER_THUMBS = Path(os.environ.get("XDG_CONFIG_HOME") or (Path.home() / ".config")) / "hypr" / "custom" / "scripts" / "mpvpaper_thumbnails"
SUBDIRS = {
    "thumbs": CACHE_ROOT / "thumbs",
    "frames": CACHE_ROOT / "frames",
    "blur": CACHE_ROOT / "blur",
    "themes": CACHE_ROOT / "themes",
}
LIMITS = {
    "thumbs": 128,
    "frames": 32,
    "blur": 48,
    "themes": 32,
}
LIVE_EXTS = {".mp4", ".webm", ".mkv", ".avi", ".mov", ".gif", ".m4v", ".ogv"}


def ensure_dirs():
    for d in SUBDIRS.values():
        d.mkdir(parents=True, exist_ok=True)


def fingerprint(path: str) -> str:
    real = os.path.realpath(path)
    st = os.stat(real)
    payload = f"{real}|{st.st_size}|{st.st_mtime_ns}".encode("utf-8", errors="surrogateescape")
    return hashlib.md5(payload).hexdigest()[:16]


def touch(path: Path):
    try:
        os.utime(path, None)
    except OSError:
        pass


def atomic_write_bytes(target: Path, data: bytes):
    target.parent.mkdir(parents=True, exist_ok=True)
    tmp = target.with_name(f".{target.name}.{os.getpid()}.tmp")
    try:
        with open(tmp, "wb") as f:
            f.write(data)
        os.replace(tmp, target)
    finally:
        if tmp.exists():
            try:
                tmp.unlink()
            except OSError:
                pass


def atomic_copy(src: Path, dst: Path):
    dst.parent.mkdir(parents=True, exist_ok=True)
    tmp = dst.with_name(f".{dst.name}.{os.getpid()}.tmp")
    try:
        shutil.copyfile(src, tmp)
        os.replace(tmp, dst)
    finally:
        if tmp.exists():
            try:
                tmp.unlink()
            except OSError:
                pass


def cleanup_tmp_files(directory: Path, age_s: float = 60.0) -> int:
    if not directory.is_dir():
        return 0
    now = time.time()
    removed = 0
    for p in directory.iterdir():
        if not p.is_file():
            continue
        if ".tmp." in p.name or p.name.endswith(".tmp") or p.name.endswith(".tmp.gz"):
            try:
                if age_s <= 0 or (now - p.stat().st_mtime > age_s):
                    p.unlink()
                    removed += 1
            except OSError:
                pass
    return removed


def prune_files(directory: Path, limit: int):
    if not directory.is_dir():
        return
    cleanup_tmp_files(directory, age_s=60.0)
    entries = []
    for p in directory.iterdir():
        if not p.is_file():
            continue
        try:
            entries.append((p.stat().st_mtime, p))
        except OSError:
            continue
    if len(entries) <= limit:
        return
    entries.sort(key=lambda x: x[0])
    for _, old in entries[: len(entries) - limit]:
        try:
            old.unlink()
        except OSError:
            pass


def prune_themes(directory: Path, limit: int):
    if not directory.is_dir():
        return
    cleanup_tmp_files(directory, age_s=60.0)
    entries = []
    for p in directory.iterdir():
        if p.is_file() and p.name.endswith(".json.gz"):
            try:
                entries.append((p.stat().st_mtime, p, False))
            except OSError:
                continue
        elif p.is_dir():
            meta = p / "meta.json"
            try:
                mt = meta.stat().st_mtime if meta.is_file() else p.stat().st_mtime
            except OSError:
                mt = 0
            entries.append((mt, p, True))
    if len(entries) <= limit:
        return
    entries.sort(key=lambda x: x[0])
    for _, old, is_dir in entries[: len(entries) - limit]:
        if is_dir:
            shutil.rmtree(old, ignore_errors=True)
        else:
            try:
                old.unlink()
            except OSError:
                pass


def run_ffmpeg(args: list[str], nice: bool = False) -> bool:
    cmd = (["nice", "-n", "10"] if nice and shutil.which("nice") else []) + [
        "ffmpeg", "-y", "-nostdin", "-loglevel", "error", *args
    ]
    try:
        r = subprocess.run(cmd, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return r.returncode == 0
    except OSError:
        return False


INDEX_PATH = CACHE_ROOT / "index.json"


def load_index() -> dict:
    if INDEX_PATH.is_file():
        try:
            data = json.loads(INDEX_PATH.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                return {
                    "thumbs": data.get("thumbs") if isinstance(data.get("thumbs"), dict) else {},
                    "frames": data.get("frames") if isinstance(data.get("frames"), dict) else {},
                    "blur": data.get("blur") if isinstance(data.get("blur"), dict) else {},
                }
        except Exception:
            pass
    return {"thumbs": {}, "frames": {}, "blur": {}}


def save_index(idx: dict):
    # Prune entries whose cached output or source file disappeared
    cleaned = {"thumbs": {}, "frames": {}, "blur": {}}
    for section in ("thumbs", "frames"):
        for src, out in (idx.get(section) or {}).items():
            if src and out and os.path.isfile(src) and os.path.isfile(out):
                cleaned[section][src] = out
    for key, entry in (idx.get("blur") or {}).items():
        if not isinstance(entry, dict):
            continue
        src = key.split("|r", 1)[0]
        bp = entry.get("blurPath") or ""
        ap = entry.get("avgPath") or ""
        if not src or not os.path.isfile(src):
            continue
        if bp and not os.path.isfile(bp):
            continue
        if ap and not os.path.isfile(ap):
            continue
        if bp or ap:
            cleaned["blur"][key] = {"blurPath": bp, "avgPath": ap}
    atomic_write_bytes(INDEX_PATH, json.dumps(cleaned, separators=(",", ":")).encode("utf-8"))


def ensure_frame0(video_path: str, force: bool = False) -> str | None:
    if not video_path or not os.path.isfile(video_path):
        return None
    ensure_dirs()
    fp = fingerprint(video_path)
    out = SUBDIRS["frames"] / f"{fp}_f0.jpg"
    idx = load_index()
    if not force and out.is_file() and out.stat().st_size > 0:
        touch(out)
        if idx["frames"].get(video_path) != str(out):
            idx["frames"][video_path] = str(out)
            save_index(idx)
        return str(out)
    tmp = out.with_name(f"{out.name}.{os.getpid()}.tmp.jpg")
    # Cap width at 2560px with -q:v 3: ~58% smaller than 4K -q:v 2, visually identical on 2880x1800.
    ok = run_ffmpeg([
        "-i", video_path, "-frames:v", "1",
        "-vf", "scale='min(2560,iw)':-2:flags=lanczos",
        "-q:v", "3", str(tmp)
    ])
    if ok and tmp.is_file() and tmp.stat().st_size > 0:
        os.replace(tmp, out)
        prune_files(SUBDIRS["frames"], LIMITS["frames"])
        idx["frames"][video_path] = str(out)
        save_index(idx)
        return str(out)
    tmp.unlink(missing_ok=True)
    return None


def ensure_avg_base(video_path: str, width: int = 960, samples: int = 12, force: bool = False) -> str | None:
    if not video_path or not os.path.isfile(video_path):
        return None
    ensure_dirs()
    fp = fingerprint(video_path)
    out = SUBDIRS["blur"] / f"{fp}_avg.webp"
    legacy_jpg = SUBDIRS["blur"] / f"{fp}_avg.jpg"
    if not force and out.is_file() and out.stat().st_size > 0:
        touch(out)
        return str(out)

    tmp = out.with_name(f"{out.name}.{os.getpid()}.tmp.webp")
    ext = Path(video_path).suffix.lower()

    duration = None
    if ext != ".gif" and shutil.which("ffprobe"):
        try:
            r = subprocess.run(
                ["ffprobe", "-v", "error", "-show_entries", "format=duration",
                 "-of", "default=noprint_wrappers=1:nokey=1", video_path],
                capture_output=True, text=True, timeout=5
            )
            val = (r.stdout or "").strip().splitlines()
            if val:
                d = float(val[0])
                if d > 0.6:
                    duration = d
        except Exception:
            duration = None

    ok = False
    if duration is not None:
        in_args: list[str] = []
        parts: list[str] = []
        mix_ins = []
        denom = max(1, samples - 1)
        for i in range(samples):
            t = duration * (0.02 + 0.94 * i / denom)
            in_args.extend(["-ss", f"{t:.3f}", "-i", video_path])
            parts.append(f"[{i}:v]scale={width}:-2:flags=bilinear,format=rgb24[v{i}]")
            mix_ins.append(f"[v{i}]")
        weights = " ".join(["1"] * samples)
        fc = ";".join(parts) + ";" + "".join(mix_ins) + f"mix=inputs={samples}:weights='{weights}':duration=shortest,format=rgb24[out]"
        ok = run_ffmpeg([
            *in_args, "-filter_complex", fc, "-map", "[out]",
            "-frames:v", "1", "-c:v", "libwebp", "-q:v", "92", "-compression_level", "4", str(tmp)
        ], nice=True)

    if not (ok and tmp.is_file() and tmp.stat().st_size > 0):
        weights = " ".join(["1"] * samples)
        ok = run_ffmpeg(
            ["-i", video_path, "-vf", f"scale={width}:-2:flags=bilinear,tmix=frames={samples}:weights='{weights}'",
             "-frames:v", "1", "-c:v", "libwebp", "-q:v", "92", "-compression_level", "4", str(tmp)],
            nice=True,
        )

    if not (ok and tmp.is_file() and tmp.stat().st_size > 0):
        ok = run_ffmpeg(
            ["-i", video_path, "-vf", f"scale={width}:-2:flags=bilinear",
             "-frames:v", "1", "-c:v", "libwebp", "-q:v", "92", "-compression_level", "4", str(tmp)],
            nice=True,
        )

    if ok and tmp.is_file() and tmp.stat().st_size > 0:
        os.replace(tmp, out)
        legacy_jpg.unlink(missing_ok=True)
        prune_files(SUBDIRS["blur"], LIMITS["blur"])
        return str(out)
    tmp.unlink(missing_ok=True)
    return None


def cmd_thumbs(args):
    directory = args.dir
    size = max(64, int(args.size))
    force = args.force
    if not directory or not os.path.isdir(directory):
        return 0
    ensure_dirs()
    if not shutil.which("ffmpeg"):
        return 0

    files = []
    try:
        for entry in os.scandir(directory):
            if not entry.is_file():
                continue
            if Path(entry.name).suffix.lower() in LIVE_EXTS:
                files.append(entry.path)
    except OSError:
        return 0
    files.sort()

    idx = load_index()
    idx_dirty = False
    generated = False
    for fpath in files:
        try:
            fp = fingerprint(fpath)
        except OSError:
            continue
        out = SUBDIRS["thumbs"] / f"{fp}_{size}.jpg"
        if not force and out.is_file() and out.stat().st_size > 0:
            touch(out)
            if idx["thumbs"].get(fpath) != str(out):
                idx["thumbs"][fpath] = str(out)
                idx_dirty = True
            print(f"READY\t{fpath}\t{out}", flush=True)
            continue

        tmp = out.with_name(f"{out.name}.{os.getpid()}.tmp.jpg")
        ext = Path(fpath).suffix.lower()
        ok = False
        if ext != ".gif":
            ok = run_ffmpeg(
                ["-ss", "00:00:01", "-i", fpath, "-frames:v", "1",
                 "-vf", f"scale={size}:-2:force_original_aspect_ratio=decrease",
                 "-q:v", "4", str(tmp)],
                nice=True,
            )
        if not (ok and tmp.is_file() and tmp.stat().st_size > 0):
            ok = run_ffmpeg(
                ["-i", fpath, "-frames:v", "1",
                 "-vf", f"scale={size}:-2:force_original_aspect_ratio=decrease",
                 "-q:v", "4", str(tmp)],
                nice=True,
            )
        if ok and tmp.is_file() and tmp.stat().st_size > 0:
            os.replace(tmp, out)
            generated = True
            idx["thumbs"][fpath] = str(out)
            idx_dirty = True
            print(f"READY\t{fpath}\t{out}", flush=True)
        else:
            tmp.unlink(missing_ok=True)

    if idx_dirty or not INDEX_PATH.is_file():
        save_index(idx)
    if generated:
        prune_files(SUBDIRS["thumbs"], LIMITS["thumbs"])
    return 0


def _record_blur_index(key_src: str, rad: int, use_avg: bool, blur_path: str, avg_path: str):
    idx = load_index()
    blur_map = idx.setdefault("blur", {})
    prefix = f"{key_src}|r"
    suffix = f"|a{1 if use_avg else 0}"
    for k in list(blur_map.keys()):
        if k.startswith(prefix) and k.endswith(suffix):
            del blur_map[k]
    blur_map[f"{key_src}|r{rad}{suffix}"] = {"blurPath": blur_path, "avgPath": avg_path}
    save_index(idx)


def _cleanup_stale_blur_radii(fp: str, suffix: str, keep_name: str):
    blur_dir = SUBDIRS["blur"]
    if not blur_dir.is_dir():
        return
    pat = re.compile(rf"^{re.escape(fp)}_r\d+{re.escape(suffix)}\.(png|webp)$")
    for p in blur_dir.iterdir():
        if p.is_file() and p.name != keep_name and pat.match(p.name):
            try:
                p.unlink()
            except OSError:
                pass


def cmd_blur(args):
    src = args.path
    rad = max(0, int(round(float(args.radius))))
    use_avg = bool(args.avg)
    force = bool(args.force)
    key_src = (getattr(args, "key_path", "") or "").strip() or src

    if not src or not os.path.isfile(src):
        return 1
    ensure_dirs()
    cleanup_tmp_files(SUBDIRS["blur"], age_s=60.0)

    fp_target = key_src if os.path.isfile(key_src) else src
    avg_base = ""
    work_src = src
    if use_avg:
        base = ensure_avg_base(src, force=force)
        if not base:
            return 1
        avg_base = base
        work_src = base

    if rad == 0:
        _record_blur_index(fp_target, 0, use_avg, "", avg_base)
        print(f"BLUR\t{work_src}\t{avg_base}", flush=True)
        return 0

    fp = fingerprint(fp_target)
    suffix = "_avg" if use_avg else ""
    out = SUBDIRS["blur"] / f"{fp}_r{rad}{suffix}.webp"
    if not force and out.is_file() and out.stat().st_size > 0:
        touch(out)
        _cleanup_stale_blur_radii(fp, suffix, out.name)
        _record_blur_index(fp_target, rad, use_avg, str(out), avg_base)
        print(f"BLUR\t{out}\t{avg_base}", flush=True)
        return 0

    # Adaptive Nyquist width + true 24-bit lossless RGB WebP:
    # zero JPEG 4:2:0 chroma blocking/banding, ~50-74% smaller on disk & ~64% less VRAM.
    if rad >= 20:
        w = 768
    elif rad >= 10:
        w = 960
    else:
        w = 1280
    sigma = max(1.0, round(rad * 0.42 * (w / 1600.0), 2))
    tmp = out.with_name(f"{out.name}.{os.getpid()}.tmp.webp")
    ok = run_ffmpeg(
        ["-i", work_src, "-vf", f"scale={w}:-2:flags=lanczos,gblur=sigma={sigma}:steps=6",
         "-frames:v", "1", "-c:v", "libwebp", "-lossless", "1", "-compression_level", "4", str(tmp)],
        nice=True,
    )
    if ok and tmp.is_file() and tmp.stat().st_size > 0:
        os.replace(tmp, out)
        _cleanup_stale_blur_radii(fp, suffix, out.name)
        prune_files(SUBDIRS["blur"], LIMITS["blur"])
        _record_blur_index(fp_target, rad, use_avg, str(out), avg_base)
        print(f"BLUR\t{out}\t{avg_base}", flush=True)
        return 0
    tmp.unlink(missing_ok=True)
    return 1


def _hash_matugen_inputs(matugen_cfg: Path, templates_dir: Path, termscheme: Path) -> str:
    h = hashlib.sha256()
    if matugen_cfg.is_file():
        h.update(matugen_cfg.read_bytes())
    h.update(b"|")
    if templates_dir.is_dir():
        items = []
        for p in sorted(templates_dir.rglob("*")):
            if p.is_file():
                try:
                    st = p.stat()
                    items.append(f"{p.relative_to(templates_dir)}:{st.st_size}:{st.st_mtime_ns}")
                except OSError:
                    continue
        h.update(";".join(items).encode("utf-8", errors="ignore"))
    h.update(b"|")
    if termscheme.is_file():
        try:
            st = termscheme.stat()
            h.update(f"{st.st_size}:{st.st_mtime_ns}".encode("ascii"))
        except OSError:
            pass
    return h.hexdigest()[:16]


def _compute_theme_key(args) -> str | None:
    src = args.path
    if not src or not os.path.isfile(src):
        return None
    fp = fingerprint(src)
    matugen_cfg = Path(args.matugen_config).expanduser()
    templates_dir = matugen_cfg.parent / "templates"
    termscheme = Path(__file__).resolve().parent.parent / "colors" / "terminal" / "scheme-base.json"
    tpl_hash = _hash_matugen_inputs(matugen_cfg, templates_dir, termscheme)
    raw = "|".join([
        fp,
        args.mode or "",
        args.type or "",
        str(args.force_dark or "0"),
        str(args.harmony or ""),
        str(args.threshold or ""),
        str(args.boost or ""),
        tpl_hash,
    ])
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()[:20]


def cmd_theme_key(args):
    key = _compute_theme_key(args)
    if not key:
        return 1
    print(key)
    return 0


def _restore_theme_bundle(key: str, state_dir: Path) -> tuple[bool, str, int]:
    colors_json = state_dir / "user" / "generated" / "colors.json"
    color_txt = state_dir / "user" / "generated" / "color.txt"
    scss = state_dir / "user" / "generated" / "material_colors.scss"
    current_hash = f"{_file_sha256(colors_json)}|{_file_sha256(color_txt)}|{_file_sha256(scss)}"

    # Packed gzip bundle (primary format: 1 inode per theme, ~70% smaller)
    gz_path = SUBDIRS["themes"] / f"{key}.json.gz"
    if gz_path.is_file():
        try:
            with gzip.open(gz_path, "rt", encoding="utf-8") as f:
                data = json.load(f)
            files = data.get("files") or []
            if not isinstance(files, list) or not files:
                return (False, "", 1)
            changed = 0 if (data.get("colors_hash") and data.get("colors_hash") == current_hash) else 1
            for entry in files:
                dst = Path(entry["dst"])
                raw = base64.b64decode(entry["b64"].encode("ascii"))
                atomic_write_bytes(dst, raw)
            touch(gz_path)
            return (True, data.get("scheme", ""), changed)
        except Exception:
            return (False, "", 1)

    # Legacy uncompressed directory fallback
    bundle = SUBDIRS["themes"] / key
    meta_path = bundle / "meta.json"
    outputs_dir = bundle / "outputs"

    if not meta_path.is_file() or not outputs_dir.is_dir():
        return (False, "", 1)

    try:
        meta = json.loads(meta_path.read_text(encoding="utf-8"))
        mapping = meta["outputs"]
        if not isinstance(mapping, dict) or not mapping:
            return (False, "", 1)
    except Exception:
        return (False, "", 1)

    for snap_name in mapping:
        if not (outputs_dir / snap_name).is_file():
            return (False, "", 1)

    changed = 0 if (meta.get("colors_hash") and meta.get("colors_hash") == current_hash) else 1

    for snap_name, dst_str in mapping.items():
        atomic_copy(outputs_dir / snap_name, Path(dst_str))

    touch(meta_path)
    return (True, meta.get("scheme", ""), changed)


def cmd_theme_try_restore(args):
    key = _compute_theme_key(args)
    if not key:
        print("MISS\t", flush=True)
        return 1
    state_dir = Path(os.path.expanduser(args.state_dir))
    ok, scheme, changed = _restore_theme_bundle(key, state_dir)
    if ok:
        print(f"HIT\t{key}\t{scheme}\t{changed}", flush=True)
        return 0
    print(f"MISS\t{key}", flush=True)
    return 1


def _collect_matugen_outputs(matugen_cfg: Path) -> list[Path]:
    if not matugen_cfg.is_file():
        return []
    try:
        data = tomllib.loads(matugen_cfg.read_text(encoding="utf-8"))
    except Exception:
        return []
    templates = data.get("templates") or {}
    outs = []
    seen = set()
    for _, entry in sorted(templates.items()):
        if not isinstance(entry, dict):
            continue
        out_raw = entry.get("output_path")
        if not out_raw:
            continue
        p = Path(os.path.expandvars(os.path.expanduser(str(out_raw))))
        s = str(p)
        if s not in seen:
            seen.add(s)
            outs.append(p)
    return outs


def _file_sha256(path: Path) -> str:
    if not path.is_file():
        return ""
    try:
        return hashlib.sha256(path.read_bytes()).hexdigest()[:16]
    except OSError:
        return ""


def cmd_theme_save(args):
    ensure_dirs()
    key = args.key
    state_dir = Path(os.path.expanduser(args.state_dir))
    matugen_cfg = Path(os.path.expanduser(args.matugen_config))
    gz_path = SUBDIRS["themes"] / f"{key}.json.gz"
    tmp_gz = SUBDIRS["themes"] / f".{key}.{os.getpid()}.tmp.gz"

    targets = _collect_matugen_outputs(matugen_cfg)
    scss = state_dir / "user" / "generated" / "material_colors.scss"
    if scss not in targets:
        targets.append(scss)

    files = []
    for dst in targets:
        if not dst.is_file():
            continue
        try:
            files.append({
                "dst": str(dst),
                "b64": base64.b64encode(dst.read_bytes()).decode("ascii"),
            })
        except OSError:
            continue

    if not files:
        return 1

    colors_json = state_dir / "user" / "generated" / "colors.json"
    color_txt = state_dir / "user" / "generated" / "color.txt"
    colors_hash = f"{_file_sha256(colors_json)}|{_file_sha256(color_txt)}|{_file_sha256(scss)}"

    payload = {
        "scheme": args.scheme or "",
        "mode": args.mode or "",
        "colors_hash": colors_hash,
        "saved_at": int(time.time()),
        "files": files,
    }
    try:
        with gzip.open(tmp_gz, "wb", compresslevel=6) as f:
            f.write(json.dumps(payload, separators=(",", ":")).encode("utf-8"))
        os.replace(tmp_gz, gz_path)
    finally:
        if tmp_gz.exists():
            tmp_gz.unlink(missing_ok=True)

    legacy_dir = SUBDIRS["themes"] / key
    if legacy_dir.is_dir():
        shutil.rmtree(legacy_dir, ignore_errors=True)
    prune_themes(SUBDIRS["themes"], LIMITS["themes"])
    return 0


def _pack_legacy_theme_dir(bundle: Path) -> bool:
    meta_path = bundle / "meta.json"
    outputs_dir = bundle / "outputs"
    if not meta_path.is_file() or not outputs_dir.is_dir():
        return False
    try:
        meta = json.loads(meta_path.read_text(encoding="utf-8"))
        mapping = meta.get("outputs") or {}
        if not isinstance(mapping, dict) or not mapping:
            return False
        files = []
        for snap_name, dst_str in mapping.items():
            snap = outputs_dir / snap_name
            if not snap.is_file():
                return False
            files.append({
                "dst": str(dst_str),
                "b64": base64.b64encode(snap.read_bytes()).decode("ascii"),
            })
        payload = {
            "scheme": meta.get("scheme", ""),
            "mode": meta.get("mode", ""),
            "colors_hash": meta.get("colors_hash", ""),
            "saved_at": meta.get("saved_at", int(time.time())),
            "files": files,
        }
        gz_path = SUBDIRS["themes"] / f"{bundle.name}.json.gz"
        tmp_gz = SUBDIRS["themes"] / f".{bundle.name}.{os.getpid()}.tmp.gz"
        try:
            with gzip.open(tmp_gz, "wb", compresslevel=6) as f:
                f.write(json.dumps(payload, separators=(",", ":")).encode("utf-8"))
            os.replace(tmp_gz, gz_path)
        finally:
            if tmp_gz.exists():
                tmp_gz.unlink(missing_ok=True)
        shutil.rmtree(bundle, ignore_errors=True)
        return True
    except Exception:
        return False


def cmd_theme_restore(args):
    state_dir = Path(os.path.expanduser(args.state_dir))
    ok, scheme, changed = _restore_theme_bundle(args.key, state_dir)
    if ok:
        print(f"HIT\t{scheme}\t{changed}", flush=True)
        return 0
    print("MISS")
    return 1


def _dir_size_bytes(path: Path) -> tuple[int, int]:
    if not path.exists():
        return (0, 0)
    files = [p for p in path.rglob("*") if p.is_file()]
    return (len(files), sum(p.stat().st_size for p in files))


def cmd_status(_args):
    ensure_dirs()
    counts = {}
    total = 0
    for name, d in SUBDIRS.items():
        if name == "themes":
            gz_files = [p for p in d.iterdir() if p.is_file() and p.name.endswith(".json.gz")]
            dirs = [p for p in d.iterdir() if p.is_dir()]
            counts[name] = len(gz_files) + len(dirs)
            for p in gz_files:
                try:
                    total += p.stat().st_size
                except OSError:
                    pass
            for p in d.rglob("*"):
                if p.is_file() and not p.name.endswith(".json.gz"):
                    try:
                        total += p.stat().st_size
                    except OSError:
                        pass
        else:
            files = [p for p in d.iterdir() if p.is_file() and not p.name.endswith(".tmp")]
            counts[name] = len(files)
            for p in files:
                try:
                    total += p.stat().st_size
                except OSError:
                    pass

    grids_path = CACHE_ROOT / "grids.json"
    grids_count = 0
    if grids_path.is_file():
        try:
            total += grids_path.stat().st_size
            g = json.loads(grids_path.read_text(encoding="utf-8"))
            if isinstance(g, dict) and isinstance(g.get("grids"), dict):
                grids_count = len(g["grids"])
        except Exception:
            grids_count = 0

    print(json.dumps({
        "root": str(CACHE_ROOT),
        "totalBytes": total,
        "counts": counts,
        "gridsCount": grids_count,
    }))
    return 0


def cmd_optimize(_args):
    ensure_dirs()
    before_files, before_bytes = _dir_size_bytes(CACHE_ROOT)
    legacy_files, legacy_bytes = _dir_size_bytes(LEGACY_MPVPAPER_THUMBS)

    tmp_removed = 0
    for d in SUBDIRS.values():
        tmp_removed += cleanup_tmp_files(d, age_s=0.0)

    themes_packed = 0
    for p in list(SUBDIRS["themes"].iterdir()):
        if p.is_dir():
            if _pack_legacy_theme_dir(p):
                themes_packed += 1

    legacy_mpv_removed = False
    if LEGACY_MPVPAPER_THUMBS.exists():
        shutil.rmtree(LEGACY_MPVPAPER_THUMBS, ignore_errors=True)
        legacy_mpv_removed = True

    legacy_blur_removed = 0
    for p in list(SUBDIRS["blur"].iterdir()):
        if p.is_file() and (p.suffix == ".png" or p.name.endswith("_avg.jpg")):
            try:
                p.unlink()
                legacy_blur_removed += 1
            except OSError:
                pass

    frames_recompressed = 0
    for p in list(SUBDIRS["frames"].iterdir()):
        if not p.is_file() or not p.name.endswith("_f0.jpg"):
            continue
        if p.stat().st_size > 300 * 1024:
            tmp = p.with_name(f"{p.name}.{os.getpid()}.tmp.jpg")
            ok = run_ffmpeg([
                "-i", str(p), "-frames:v", "1",
                "-vf", "scale='min(2560,iw)':-2:flags=lanczos",
                "-q:v", "3", str(tmp)
            ], nice=True)
            if ok and tmp.is_file() and 0 < tmp.stat().st_size < p.stat().st_size:
                os.replace(tmp, p)
                frames_recompressed += 1
            else:
                tmp.unlink(missing_ok=True)

    grids_pruned = 0
    grids_path = CACHE_ROOT / "grids.json"
    if grids_path.is_file():
        try:
            g = json.loads(grids_path.read_text(encoding="utf-8"))
            if isinstance(g, dict) and isinstance(g.get("grids"), dict):
                old_grids = g["grids"]
                new_grids = {}
                for k, v in old_grids.items():
                    src_path = k.split("|", 1)[0]
                    if src_path and os.path.isfile(src_path) and "mpvpaper_thumbnails" not in src_path:
                        new_grids[k] = v
                    else:
                        grids_pruned += 1
                new_order = [k for k in (g.get("order") or []) if k in new_grids]
                if not new_order and new_grids:
                    new_order = list(new_grids.keys())
                if grids_pruned > 0:
                    atomic_write_bytes(
                        grids_path,
                        json.dumps({"order": new_order, "grids": new_grids}, separators=(",", ":")).encode("utf-8"),
                    )
        except Exception:
            pass

    for name in ("thumbs", "frames", "blur"):
        prune_files(SUBDIRS[name], LIMITS[name])
    prune_themes(SUBDIRS["themes"], LIMITS["themes"])
    save_index(load_index())

    after_files, after_bytes = _dir_size_bytes(CACHE_ROOT)
    print(json.dumps({
        "beforeFiles": before_files + legacy_files,
        "beforeBytes": before_bytes + legacy_bytes,
        "afterFiles": after_files,
        "afterBytes": after_bytes,
        "tmpRemoved": tmp_removed,
        "themesPacked": themes_packed,
        "legacyMpvRemoved": legacy_mpv_removed,
        "legacyBlurRemoved": legacy_blur_removed,
        "framesRecompressed": frames_recompressed,
        "gridsPruned": grids_pruned,
    }, indent=2))
    return 0


def cmd_clear(_args):
    if CACHE_ROOT.exists():
        shutil.rmtree(CACHE_ROOT, ignore_errors=True)
    ensure_dirs()
    return 0


def cmd_prune(_args):
    ensure_dirs()
    for name in ("thumbs", "frames", "blur"):
        prune_files(SUBDIRS[name], LIMITS[name])
    prune_themes(SUBDIRS["themes"], LIMITS["themes"])
    save_index(load_index())
    return 0


def main():
    parser = argparse.ArgumentParser(description="Unified wallpaper cache manager")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_key = sub.add_parser("key")
    p_key.add_argument("path")

    p_f0 = sub.add_parser("frame0")
    p_f0.add_argument("path")
    p_f0.add_argument("--force", action="store_true")

    p_avg = sub.add_parser("avg-only")
    p_avg.add_argument("path")
    p_avg.add_argument("--width", type=int, default=960)
    p_avg.add_argument("--samples", type=int, default=12)
    p_avg.add_argument("--force", action="store_true")

    p_th = sub.add_parser("thumbs")
    p_th.add_argument("--dir", "-d", required=True)
    p_th.add_argument("--cache", "-c", default="")  # legacy ignored
    p_th.add_argument("--size", "-s", type=int, default=480)
    p_th.add_argument("--force", "-f", action="store_true")

    p_bl = sub.add_parser("blur")
    p_bl.add_argument("path")
    p_bl.add_argument("--key-path", default="")
    p_bl.add_argument("--radius", "-r", type=float, default=32)
    p_bl.add_argument("--avg", action="store_true")
    p_bl.add_argument("--force", "-f", action="store_true")

    default_matugen = str(Path(os.environ.get("XDG_CONFIG_HOME") or (Path.home() / ".config")) / "matugen" / "config.toml")
    default_state = str(Path(os.environ.get("XDG_STATE_HOME") or (Path.home() / ".local" / "state")) / "quickshell")

    p_tk = sub.add_parser("theme-key")
    p_tk.add_argument("path")
    p_tk.add_argument("--mode", default="dark")
    p_tk.add_argument("--type", default="auto")
    p_tk.add_argument("--force-dark", default="0")
    p_tk.add_argument("--harmony", default="")
    p_tk.add_argument("--threshold", default="")
    p_tk.add_argument("--boost", default="")
    p_tk.add_argument("--matugen-config", default=default_matugen)

    p_tr = sub.add_parser("theme-restore")
    p_tr.add_argument("key")
    p_tr.add_argument("--state-dir", default=default_state)

    p_ttr = sub.add_parser("theme-try-restore")
    p_ttr.add_argument("path")
    p_ttr.add_argument("--mode", default="dark")
    p_ttr.add_argument("--type", default="auto")
    p_ttr.add_argument("--force-dark", default="0")
    p_ttr.add_argument("--harmony", default="")
    p_ttr.add_argument("--threshold", default="")
    p_ttr.add_argument("--boost", default="")
    p_ttr.add_argument("--state-dir", default=default_state)
    p_ttr.add_argument("--matugen-config", default=default_matugen)

    p_ts = sub.add_parser("theme-save")
    p_ts.add_argument("key")
    p_ts.add_argument("--scheme", default="")
    p_ts.add_argument("--mode", default="dark")
    p_ts.add_argument("--state-dir", default=default_state)
    p_ts.add_argument("--matugen-config", default=default_matugen)

    sub.add_parser("status")
    sub.add_parser("clear")
    sub.add_parser("prune")
    sub.add_parser("optimize")

    args = parser.parse_args()
    if args.cmd == "key":
        print(fingerprint(args.path))
        return 0
    if args.cmd == "frame0":
        out = ensure_frame0(args.path, force=args.force)
        if not out:
            return 1
        print(out)
        return 0
    if args.cmd == "avg-only":
        out = ensure_avg_base(args.path, width=args.width, samples=args.samples, force=args.force)
        if not out:
            return 1
        print(out)
        return 0
    if args.cmd == "thumbs":
        return cmd_thumbs(args)
    if args.cmd == "blur":
        return cmd_blur(args)
    if args.cmd == "theme-key":
        return cmd_theme_key(args)
    if args.cmd == "theme-restore":
        return cmd_theme_restore(args)
    if args.cmd == "theme-try-restore":
        return cmd_theme_try_restore(args)
    if args.cmd == "theme-save":
        return cmd_theme_save(args)
    if args.cmd == "status":
        return cmd_status(args)
    if args.cmd == "clear":
        return cmd_clear(args)
    if args.cmd == "prune":
        return cmd_prune(args)
    if args.cmd == "optimize":
        return cmd_optimize(args)
    return 1


if __name__ == "__main__":
    sys.exit(main())
