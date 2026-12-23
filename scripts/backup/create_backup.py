#!/usr/bin/env python3
"""Create a self-contained, integrity-verified ZIP backup of FeatherQs, Hyprland, and companion configs."""

import argparse
import getpass
import hashlib
import json
import os
import posixpath
import shutil
import socket
import stat
import subprocess
import sys
import tempfile
import time
import zipfile
from pathlib import Path

MAX_ASSET_BYTES = 200 * 1024 * 1024
IMAGE_EXTS = {".png", ".jpg", ".jpeg", ".webp", ".gif", ".svg", ".bmp"}
AVATAR_DIR_MAX_FILES = 25
AVATAR_DIR_MAX_BYTES = 25 * 1024 * 1024

COMPANION_CONFIG_ENTRIES = (
    "matugen",
    "gtk-3.0",
    "gtk-4.0",
    "qt5ct",
    "qt6ct",
    "Kvantum",
    "kdeglobals",
    "xsettingsd",
    "fontconfig",
    "fish",
    "kitty",
    "foot",
    "alacritty",
    "wezterm",
    "ghostty",
    "starship.toml",
    "fastfetch",
    "btop",
    "cava",
    "zellij",
    "tmux",
    "rofi",
    "fuzzel",
    "wofi",
    "wlogout",
    "swaync",
    "mako",
    "dunst",
    "waybar",
    "easyeffects",
    "MangoHud",
    "mpv",
    "yazi",
    "ranger",
    "dolphinrc",
    "konsolerc",
    "katerc",
    "mimeapps.list",
    "user-dirs.dirs",
    "environment.d",
    "systemd/user",
    "autostart",
    "fcitx5",
    "satty",
    "swappy",
)

COMPANION_SHARE_ENTRIES = (
    "color-schemes",
    "konsole",
    "easyeffects/output",
    "shell-webapps",
)

HOME_DOTFILES = (
    ".face",
    ".face.icon",
    ".zshrc",
    ".bashrc",
    ".bash_profile",
    ".profile",
)

EXCLUDED_TOP_DIRS = {
    ".ssh",
    ".gnupg",
    ".pki",
    ".cache",
    "Backups",
    "dconf",
    "keyrings",
}

SKIP_DIR_NAMES = {
    ".git",
    "__pycache__",
    "node_modules",
    ".venv",
    "venv",
    "dconf",
    "keyrings",
    ".cache",
}

SKIP_FILE_SUFFIXES = (".pyc", ".pyo", ".tmp", ".swp", ".sock", ".socket", ".pid", ".lock")

GSETTINGS_KEYS = (
    ("org.gnome.desktop.interface", "color-scheme"),
    ("org.gnome.desktop.interface", "gtk-theme"),
    ("org.gnome.desktop.interface", "icon-theme"),
    ("org.gnome.desktop.interface", "cursor-theme"),
    ("org.gnome.desktop.interface", "font-name"),
)


def is_excluded_rel(rel_posix):
    parts = rel_posix.split("/")
    if not parts:
        return True
    if parts[0] in EXCLUDED_TOP_DIRS:
        return True
    if any(p in SKIP_DIR_NAMES for p in parts):
        return True
    if ".config/dconf" in rel_posix or ".local/share/keyrings" in rel_posix:
        return True
    base = parts[-1]
    if base.startswith("Singleton") or base.startswith(".tmp."):
        return True
    if base.endswith(SKIP_FILE_SUFFIXES):
        return True
    if rel_posix.count("/") >= 3 and base.startswith("apply_") and base.endswith(".sh"):
        return True
    return False


def is_shell_dir_skip(rel_posix, shell_rel):
    if not shell_rel or not rel_posix.startswith(shell_rel + "/"):
        return False
    sub = rel_posix[len(shell_rel) + 1:]
    base = sub.rsplit("/", 1)[-1]
    if "/" not in sub and base.startswith("apply_") and base.endswith(".sh"):
        return True
    return False


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def _resolve_local_file(raw, home_resolved, backups_dir):
    if not isinstance(raw, str):
        return None
    p_str = raw.strip()
    if not p_str or p_str.startswith(("http://", "https://", "data:")):
        return None
    if p_str.startswith("file://"):
        p_str = p_str[7:]
    p_str = os.path.expanduser(p_str)
    p = Path(p_str)
    if not p.is_absolute():
        p = home_resolved / p
    try:
        rp = p.resolve()
    except OSError:
        return None
    try:
        rel = rp.relative_to(home_resolved)
    except ValueError:
        return None
    try:
        rp.relative_to(backups_dir)
        return None
    except ValueError:
        pass
    if rp.is_file():
        return (rel.as_posix(), rp)
    return None


def _collect_json_wallpaper_refs(obj, out_list):
    if isinstance(obj, dict):
        for k, v in obj.items():
            if k in ("wallpaperPath", "lockWall", "centeredWallpaperImage", "thumbnailPath") and isinstance(v, str) and v:
                out_list.append(v)
            elif k == "tree" and isinstance(v, str) and v.strip():
                try:
                    _collect_collage_imgs(json.loads(v), out_list)
                except Exception:
                    pass
            elif isinstance(v, (dict, list)):
                _collect_json_wallpaper_refs(v, out_list)
    elif isinstance(obj, list):
        for item in obj:
            if isinstance(item, (dict, list)):
                _collect_json_wallpaper_refs(item, out_list)


def _collect_collage_imgs(node, out_list):
    stack = [node]
    while stack:
        cur = stack.pop()
        if isinstance(cur, dict):
            if cur.get("t") == "leaf" and isinstance(cur.get("img"), str) and cur["img"]:
                out_list.append(cur["img"])
            for v in cur.values():
                if isinstance(v, (dict, list)):
                    stack.append(v)
        elif isinstance(cur, list):
            stack.extend(cur)


def collect_referenced_assets(home_path):
    """Return list of (category, rel_posix, abs_path) for wallpapers, avatars, and assets."""
    home_resolved = home_path.resolve()
    backups_dir = (home_resolved / "Backups").resolve()
    cfg_path = home_path / ".config" / "illogical-impulse" / "config.json"
    data = {}
    if cfg_path.is_file():
        try:
            loaded = json.loads(cfg_path.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                data = loaded
        except Exception:
            data = {}

    wallpapers_raw = []
    avatars_raw = []
    assets_raw = []

    bg = data.get("background") if isinstance(data.get("background"), dict) else {}
    for key in ("wallpaperPath", "lockWall", "centeredWallpaperImage", "thumbnailPath"):
        val = bg.get(key)
        if isinstance(val, str) and val:
            wallpapers_raw.append(val)

    collage = bg.get("collage") if isinstance(bg.get("collage"), dict) else {}
    tree_str = collage.get("tree")
    if isinstance(tree_str, str) and tree_str.strip():
        try:
            _collect_collage_imgs(json.loads(tree_str), wallpapers_raw)
        except Exception:
            pass

    presets_dir = home_path / ".config" / "illogical-impulse" / "presets"
    if presets_dir.is_dir():
        for pf in sorted(presets_dir.glob("*.json")):
            try:
                _collect_json_wallpaper_refs(json.loads(pf.read_text(encoding="utf-8")), wallpapers_raw)
            except Exception:
                continue

    prof = data.get("profile") if isinstance(data.get("profile"), dict) else {}
    if isinstance(prof.get("avatarPicture"), str) and prof["avatarPicture"]:
        avatars_raw.append(prof["avatarPicture"])
    for face_dot in (".face", ".face.icon"):
        fp = home_path / face_dot
        if fp.is_file():
            avatars_raw.append(str(fp))

    # Optional extra images from profile.avatarPath ONLY if directory is small & bounded
    avatar_dir_str = prof.get("avatarPath")
    if isinstance(avatar_dir_str, str) and avatar_dir_str.strip():
        ad_str = avatar_dir_str[7:] if avatar_dir_str.startswith("file://") else avatar_dir_str
        ad_path = Path(os.path.expanduser(ad_str.strip()))
        if not ad_path.is_absolute():
            ad_path = home_resolved / ad_path
        if ad_path.is_dir():
            try:
                ad_resolved = ad_path.resolve()
                ad_resolved.relative_to(home_resolved)
                imgs = []
                total_bytes = 0
                too_big = False
                for entry in sorted(os.scandir(ad_resolved), key=lambda e: e.name):
                    if not entry.is_file():
                        continue
                    if Path(entry.name).suffix.lower() not in IMAGE_EXTS:
                        continue
                    sz = entry.stat().st_size
                    total_bytes += sz
                    imgs.append(entry.path)
                    if len(imgs) > AVATAR_DIR_MAX_FILES or total_bytes > AVATAR_DIR_MAX_BYTES:
                        too_big = True
                        break
                if not too_big:
                    avatars_raw.extend(imgs)
            except Exception:
                pass

    widgets = bg.get("widgets") if isinstance(bg.get("widgets"), dict) else {}
    for wname in ("customImage", "imageCard", "sticker"):
        wobj = widgets.get(wname) if isinstance(widgets.get(wname), dict) else {}
        if isinstance(wobj.get("path"), str) and wobj["path"]:
            assets_raw.append(wobj["path"])
    sticker = widgets.get("sticker") if isinstance(widgets.get("sticker"), dict) else {}
    sticker_items = sticker.get("items")
    if isinstance(sticker_items, list):
        for it in sticker_items:
            if isinstance(it, str) and it:
                assets_raw.append(it)
            elif isinstance(it, dict) and isinstance(it.get("path"), str) and it["path"]:
                assets_raw.append(it["path"])

    sb = data.get("sidebar") if isinstance(data.get("sidebar"), dict) else {}
    if isinstance(sb.get("bannerImage"), str) and sb["bannerImage"]:
        assets_raw.append(sb["bannerImage"])
    football = sb.get("football") if isinstance(sb.get("football"), dict) else {}
    for skey in ("goalSoundPath", "cornerSoundPath"):
        if isinstance(football.get(skey), str) and football[skey]:
            assets_raw.append(football[skey])

    ov = data.get("overlay") if isinstance(data.get("overlay"), dict) else {}
    fi = ov.get("floatingImage") if isinstance(ov.get("floatingImage"), dict) else {}
    if isinstance(fi.get("imageSource"), str) and fi["imageSource"]:
        assets_raw.append(fi["imageSource"])

    resolved = []
    seen = set()
    for category, raw_list in (("wallpapers", wallpapers_raw), ("avatars", avatars_raw), ("assets", assets_raw)):
        for raw in raw_list:
            hit = _resolve_local_file(raw, home_resolved, backups_dir)
            if not hit:
                continue
            rel_posix, rp = hit
            if rp in seen:
                continue
            seen.add(rp)
            resolved.append((category, rel_posix, rp))
    return resolved


def find_latest_backup(output_dir):
    if not output_dir.is_dir():
        return {"found": False}
    zips = sorted(
        (p for p in output_dir.glob("*.zip") if p.is_file()),
        key=lambda p: p.stat().st_mtime,
        reverse=True,
    )
    if not zips:
        return {"found": False}
    zp = zips[0]
    size_bytes = zp.stat().st_size
    file_count = 0
    created_at = time.strftime("%Y-%m-%dT%H:%M:%S%z", time.localtime(zp.stat().st_mtime))
    try:
        with zipfile.ZipFile(zp, "r") as zf:
            if "manifest.json" in zf.namelist():
                m = json.loads(zf.read("manifest.json").decode("utf-8"))
                file_count = len(m.get("files", []))
                if m.get("created_at"):
                    created_at = str(m["created_at"])
            else:
                file_count = len(zf.namelist())
    except Exception:
        file_count = 0
    return {
        "found": True,
        "zip_path": str(zp),
        "zip_name": zp.name,
        "file_count": file_count,
        "size_bytes": size_bytes,
        "created_at": created_at,
    }


def capture_gsettings():
    snapshot = {}
    if not shutil.which("gsettings"):
        return snapshot
    for schema, key in GSETTINGS_KEYS:
        try:
            res = subprocess.run(
                ["gsettings", "get", schema, key],
                capture_output=True, text=True, timeout=1.5, check=False
            )
            if res.returncode == 0:
                val = res.stdout.strip()
                if val:
                    snapshot[f"{schema}:{key}"] = val
        except Exception:
            continue
    return snapshot


def build_restore_script():
    return r'''#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="${SCRIPT_DIR}/manifest.json"
FILES_DIR="${SCRIPT_DIR}/files"

YES=0
DRY_RUN=0
NO_RESTART=0

for arg in "$@"; do
    case "$arg" in
        --yes|-y) YES=1 ;;
        --dry-run) DRY_RUN=1 ;;
        --no-restart) NO_RESTART=1 ;;
        --help|-h)
            cat <<'USAGE'
Usage: bash restore.sh [--yes|-y] [--dry-run] [--no-restart]
  --yes, -y      Restore without interactive confirmation prompt
  --dry-run      Verify archive integrity and show what would be restored without changing anything
  --no-restart   Do not stop/restart Quickshell or Hyprland
USAGE
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 1
            ;;
    esac
done

if [[ "$(id -u)" -eq 0 ]]; then
    echo "Error: do not run restore.sh as root (run as your normal user)." >&2
    exit 1
fi

if ! command -v python3 >/dev/null 2>&1; then
    echo "Error: python3 is required to verify and apply this backup." >&2
    exit 1
fi

if [[ ! -f "${MANIFEST}" || ! -d "${FILES_DIR}" ]]; then
    echo "Error: manifest.json or files/ directory is missing next to restore.sh." >&2
    exit 1
fi

# 1. Verify integrity & print summary BEFORE modifying anything
python3 - "${MANIFEST}" "${SCRIPT_DIR}" "${FILES_DIR}" <<'PY_VERIFY'
import hashlib, json, os, posixpath, sys

manifest_path, script_dir, files_dir = sys.argv[1], sys.argv[2], sys.argv[3]
manifest = json.loads(open(manifest_path, "r", encoding="utf-8").read())

def validate_rel(p):
    if not isinstance(p, str) or not p or "\x00" in p or p.startswith("/"):
        raise SystemExit(f"Unsafe path in manifest: {p!r}")
    norm = posixpath.normpath(p)
    if norm == "." or norm.startswith("../") or norm == ".." or "/../" in norm:
        raise SystemExit(f"Path traversal blocked: {p!r}")
    if p != norm:
        raise SystemExit(f"Non-canonical path blocked: {p!r}")

for entry in manifest.get("files", []):
    rel = entry["path"]
    validate_rel(rel)
    arc = entry.get("archive_path")
    if arc:
        validate_rel(arc)
        src = os.path.join(script_dir, *arc.split("/"))
    else:
        src = os.path.join(files_dir, *rel.split("/"))
    if not os.path.isfile(src) or os.path.islink(src):
        raise SystemExit(f"Missing or invalid payload file: {rel} ({arc or 'files/' + rel})")
    h = hashlib.sha256()
    with open(src, "rb") as f:
        while True:
            chunk = f.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    if h.hexdigest() != entry["sha256"]:
        raise SystemExit(f"SHA-256 checksum mismatch for {rel}!")

for sym in manifest.get("symlinks", []):
    validate_rel(sym["path"])

print("=== FeatherQs Backup Verification OK ===")
print(f"Created:     {manifest.get('created_at', 'unknown')}")
print(f"Source:      {manifest.get('source_user', '?')}@{manifest.get('hostname', '?')} ({manifest.get('source_home', '?')})")
print(f"Shell dir:   {manifest.get('shell_dir_rel', 'unknown')}")
print(f"Files:       {len(manifest.get('files', []))} regular files, {len(manifest.get('symlinks', []))} symlinks")
if manifest.get("groups"):
    print("Included:    " + ", ".join(f"{k} ({v})" for k, v in manifest["groups"].items()))
PY_VERIFY

if [[ "${DRY_RUN}" -eq 1 ]]; then
    echo ""
    echo "[dry-run] Integrity verified. No changes were made to ${HOME}."
    exit 0
fi

if [[ "${YES}" -ne 1 ]]; then
    echo ""
    read -r -p "Restore into ${HOME}? Existing files will be saved in ~/.local/share/FeatherQs-pre-restore-backups first. [y/N] " ans
    case "${ans}" in
        y|Y|yes|YES|д|Д|да|ДА) ;;
        *)
            echo "Cancelled. Nothing was changed."
            exit 0
            ;;
    esac
fi

SHELL_NAME="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["shell_name"])' "${MANIFEST}")"
QS_WAS_RUNNING=0
HYPRIDLE_WAS_RUNNING=0
if [[ "${NO_RESTART}" -eq 0 ]]; then
    if pgrep -x qs >/dev/null 2>&1 || pgrep -x quickshell >/dev/null 2>&1; then
        QS_WAS_RUNNING=1
    fi
    if pgrep -x hypridle >/dev/null 2>&1; then
        HYPRIDLE_WAS_RUNNING=1
    fi
fi

restart_services() {
    if [[ "${NO_RESTART}" -eq 1 ]]; then
        return 0
    fi
    if command -v hyprctl >/dev/null 2>&1 && [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
        hyprctl reload >/dev/null 2>&1 || true
    fi
    if [[ "${HYPRIDLE_WAS_RUNNING}" -eq 1 ]] && command -v hypridle >/dev/null 2>&1; then
        pkill -x hypridle 2>/dev/null || true
        sleep 0.2
        setsid -f hypridle >/dev/null 2>&1 || true
    fi
    if [[ -n "${WAYLAND_DISPLAY:-}" || "${QS_WAS_RUNNING}" -eq 1 ]]; then
        if command -v qs >/dev/null 2>&1; then
            nohup qs -c "${SHELL_NAME}" >/dev/null 2>&1 &
            disown 2>/dev/null || true
        elif command -v quickshell >/dev/null 2>&1; then
            nohup quickshell -c "${SHELL_NAME}" >/dev/null 2>&1 &
            disown 2>/dev/null || true
        fi
    fi
}

trap restart_services EXIT

if [[ "${QS_WAS_RUNNING}" -eq 1 ]]; then
    echo "Stopping Quickshell cleanly before atomic restore..."
    pkill -x qs 2>/dev/null || true
    pkill -x quickshell 2>/dev/null || true
    sleep 0.5
fi

TIMESTAMP="$(date '+%Y-%m-%d_%H-%M-%S')"
PRE_BACKUP_DIR="${HOME}/.local/share/FeatherQs-pre-restore-backups/pre-restore-${TIMESTAMP}"

python3 - "${MANIFEST}" "${SCRIPT_DIR}" "${FILES_DIR}" "${HOME}" "${PRE_BACKUP_DIR}" <<'PY_RESTORE'
import json, os, shutil, stat, subprocess, sys, tempfile

manifest_path, script_dir, files_dir, target_home, pre_backup_dir = sys.argv[1:6]
manifest = json.loads(open(manifest_path, "r", encoding="utf-8").read())

os.makedirs(pre_backup_dir, exist_ok=True)
pre_files_dir = os.path.join(pre_backup_dir, "files")
os.makedirs(pre_files_dir, exist_ok=True)

rollback_meta = {"created": [], "replaced_files": [], "replaced_symlinks": []}

def snapshot_existing(rel):
    dst = os.path.join(target_home, *rel.split("/"))
    if not os.path.lexists(dst):
        rollback_meta["created"].append(rel)
        return
    bak = os.path.join(pre_files_dir, *rel.split("/"))
    os.makedirs(os.path.dirname(bak), exist_ok=True)
    if os.path.islink(dst):
        rollback_meta["replaced_symlinks"].append({"path": rel, "target": os.readlink(dst)})
        if os.path.lexists(bak):
            os.unlink(bak)
        os.symlink(os.readlink(dst), bak)
    elif os.path.isfile(dst):
        st = os.lstat(dst)
        rollback_meta["replaced_files"].append({"path": rel, "mode": stat.S_IMODE(st.st_mode)})
        shutil.copy2(dst, bak)

# Snapshot everything first
for entry in manifest.get("files", []):
    snapshot_existing(entry["path"])
for sym in manifest.get("symlinks", []):
    snapshot_existing(sym["path"])

# Write automatic rollback.sh
rollback_sh = os.path.join(pre_backup_dir, "rollback.sh")
meta_path = os.path.join(pre_backup_dir, "rollback_meta.json")
with open(meta_path, "w", encoding="utf-8", newline="\n") as mf:
    json.dump(rollback_meta, mf, indent=2)

rollback_code = """#!/usr/bin/env bash
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ "${1:-}" != "--yes" && "${1:-}" != "-y" ]]; then
    read -r -p "Rollback changes using ${DIR}? [y/N] " ans
    case "${ans}" in
        y|Y|yes|YES|д|Д|да|ДА) ;;
        *) echo "Cancelled."; exit 0 ;;
    esac
fi
if [[ "${2:-}" != "--no-restart" ]]; then
    pkill -x qs 2>/dev/null || true
    pkill -x quickshell 2>/dev/null || true
    sleep 0.4
fi
python3 - "${DIR}" "${HOME}" <<'PY_RB'
import json, os, shutil, sys, tempfile
d, home = sys.argv[1], sys.argv[2]
meta = json.load(open(os.path.join(d, "rollback_meta.json"), "r", encoding="utf-8"))
for rel in meta.get("created", []):
    p = os.path.join(home, *rel.split("/"))
    if os.path.islink(p) or os.path.isfile(p):
        os.unlink(p)
for entry in meta.get("replaced_files", []):
    rel = entry["path"]
    src = os.path.join(d, "files", *rel.split("/"))
    dst = os.path.join(home, *rel.split("/"))
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    if os.path.islink(dst):
        os.unlink(dst)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(dst), prefix=".tmp_rb_")
    os.close(fd)
    shutil.copy2(src, tmp)
    os.chmod(tmp, entry.get("mode", 0o644))
    os.replace(tmp, dst)
for sym in meta.get("replaced_symlinks", []):
    rel = sym["path"]
    dst = os.path.join(home, *rel.split("/"))
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    if os.path.lexists(dst):
        os.unlink(dst)
    os.symlink(sym["target"], dst)
print("Rollback complete.")
PY_RB
"""
with open(rollback_sh, "w", encoding="utf-8", newline="\n") as rf:
    rf.write(rollback_code)
os.chmod(rollback_sh, 0o755)

# Atomic file restore
for entry in manifest.get("files", []):
    rel = entry["path"]
    arc = entry.get("archive_path")
    src = os.path.join(script_dir, *arc.split("/")) if arc else os.path.join(files_dir, *rel.split("/"))
    dst = os.path.join(target_home, *rel.split("/"))
    parent = os.path.dirname(dst)
    os.makedirs(parent, exist_ok=True)
    if os.path.islink(dst):
        os.unlink(dst)
    fd, tmp = tempfile.mkstemp(dir=parent, prefix=".tmp_restore_")
    os.close(fd)
    try:
        shutil.copy2(src, tmp)
        os.chmod(tmp, entry.get("mode", 0o644))
        os.replace(tmp, dst)
    except Exception:
        if os.path.exists(tmp):
            os.unlink(tmp)
        raise

# Symlink restore
for sym in manifest.get("symlinks", []):
    rel = sym["path"]
    dst = os.path.join(target_home, *rel.split("/"))
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    if os.path.lexists(dst):
        if os.path.isdir(dst) and not os.path.islink(dst):
            shutil.rmtree(dst)
        else:
            os.unlink(dst)
    os.symlink(sym["target"], dst)

# Rewrite source_home -> target_home ONLY if home path changed
source_home = manifest.get("source_home", "").rstrip("/")
cur_home = target_home.rstrip("/")
if source_home and cur_home and source_home != cur_home:
    def rewrite_obj(obj):
        if isinstance(obj, dict):
            return {k: rewrite_obj(v) for k, v in obj.items()}
        if isinstance(obj, list):
            return [rewrite_obj(v) for v in obj]
        if isinstance(obj, str):
            if obj == source_home:
                return cur_home
            if obj.startswith(source_home + "/"):
                return cur_home + obj[len(source_home):]
            if obj.startswith("file://" + source_home + "/"):
                return "file://" + cur_home + obj[len("file://" + source_home):]
        return obj

    json_targets = [os.path.join(target_home, ".config", "illogical-impulse", "config.json")]
    presets_dir = os.path.join(target_home, ".config", "illogical-impulse", "presets")
    if os.path.isdir(presets_dir):
        for fn in os.listdir(presets_dir):
            if fn.endswith(".json"):
                json_targets.append(os.path.join(presets_dir, fn))

    for jp in json_targets:
        if not os.path.isfile(jp):
            continue
        try:
            data = json.loads(open(jp, "r", encoding="utf-8").read())
            updated = rewrite_obj(data)
            if updated != data:
                fd, tmp = tempfile.mkstemp(dir=os.path.dirname(jp), prefix=".tmp_json_")
                os.close(fd)
                with open(tmp, "w", encoding="utf-8", newline="\n") as out:
                    json.dump(updated, out, indent=2, ensure_ascii=False)
                    out.write("\n")
                os.replace(tmp, jp)
        except Exception as exc:
            print(f"Warning: could not rewrite paths in {jp}: {exc}", file=sys.stderr)

# Apply gsettings snapshot safely (non-fatal)
gs = manifest.get("gsettings") or {}
if isinstance(gs, dict) and gs and shutil.which("gsettings"):
    for full_key, val in gs.items():
        if ":" not in full_key:
            continue
        schema, key = full_key.split(":", 1)
        clean_val = val.strip().strip("'")
        try:
            subprocess.run(["gsettings", "set", schema, key, clean_val], capture_output=True, timeout=1.5, check=False)
        except Exception:
            pass

print(f"Restored {len(manifest.get('files', []))} files and {len(manifest.get('symlinks', []))} symlinks.")
print(f"Pre-restore snapshot & 1-click rollback saved to: {pre_backup_dir}")
print(f"To undo this restore: bash {rollback_sh}")
PY_RESTORE

echo "Done!"
'''


def build_readme(zip_name, created_at, shell_name):
    return f"""FeatherQs Full Configuration Backup
===================================
Archive:    {zip_name}
Created at: {created_at}
Shell:      {shell_name}

Восстановление в 1 команду (Linux / fish / bash):
-------------------------------------------------
  bash -c 'd=$(mktemp -d) && unzip -q "/path/to/{zip_name}" -d "$d" && bash "$d/restore.sh"; rm -rf "$d"'

Или вручную после распаковки:
  bash ./restore.sh

Безопасная проверка без изменений (--dry-run):
  bash ./restore.sh --dry-run

Что делает restore.sh:
  1. Проверяет SHA-256 каждого файла из manifest.json до любых изменений.
  2. Сохраняет текущие файлы в ~/.local/share/FeatherQs-pre-restore-backups/... и создаёт там rollback.sh для отката.
  3. Безопасно останавливает Quickshell, атомарно восстанавливает конфиги (Hyprland, {shell_name}, illogical-impulse, темы, терминал и ассеты) и запускает оболочку снова.
"""


def write_bytes_to_zip(zf, arcname, data_bytes, mode=0o644):
    zi = zipfile.ZipInfo(filename=arcname, date_time=time.localtime()[:6])
    zi.create_system = 3
    zi.external_attr = (stat.S_IFREG | mode) << 16
    zi.compress_type = zipfile.ZIP_DEFLATED
    zf.writestr(zi, data_bytes)


def main():
    parser = argparse.ArgumentParser(description="Create full dated ZIP backup of FeatherQs & system rice configs")
    parser.add_argument("--output-dir", default="~/Backups/FeatherQs")
    parser.add_argument("--shell-dir", default="")
    parser.add_argument("--home-dir", default="")
    parser.add_argument("--latest", action="store_true", help="Print JSON summary of the newest backup ZIP in --output-dir")
    args = parser.parse_args()

    output_dir = Path(os.path.expanduser(args.output_dir)).resolve()
    if args.latest:
        print(json.dumps(find_latest_backup(output_dir), ensure_ascii=False), flush=True)
        return

    home_path = Path(os.path.expanduser(args.home_dir) if args.home_dir else os.path.expanduser("~")).resolve()
    output_dir.mkdir(parents=True, exist_ok=True)

    if args.shell_dir:
        shell_path = Path(os.path.expanduser(args.shell_dir)).resolve()
    else:
        shell_path = Path(__file__).resolve().parent.parent.parent

    shell_name = shell_path.name
    try:
        shell_rel = shell_path.relative_to(home_path).as_posix()
    except ValueError:
        shell_rel = f".config/quickshell/{shell_name}"

    files_map = {}      # rel_posix -> (abs_path, mode, size, group)
    symlinks_map = {}   # rel_posix -> (link_target, group)
    warnings = []
    skipped_large = []
    groups = {}

    def record_group(grp):
        groups[grp] = groups.get(grp, 0) + 1

    def add_path(abs_p, rel_posix, group, max_bytes=None):
        if rel_posix in files_map or rel_posix in symlinks_map:
            return
        if is_excluded_rel(rel_posix) or is_shell_dir_skip(rel_posix, shell_rel):
            return
        try:
            st = os.lstat(abs_p)
        except OSError as exc:
            warnings.append(f"lstat failed for {rel_posix}: {exc}")
            return

        if stat.S_ISLNK(st.st_mode):
            try:
                target = os.readlink(abs_p)
            except OSError as exc:
                warnings.append(f"readlink failed for {rel_posix}: {exc}")
                return
            symlinks_map[rel_posix] = (target, group)
            record_group(group)
            return

        if stat.S_ISDIR(st.st_mode):
            try:
                with os.scandir(abs_p) as it:
                    entries = sorted(it, key=lambda e: e.name)
            except OSError as exc:
                warnings.append(f"scandir failed for {rel_posix}: {exc}")
                return
            for entry in entries:
                child_rel = f"{rel_posix}/{entry.name}" if rel_posix else entry.name
                add_path(Path(entry.path), child_rel, group, max_bytes=max_bytes)
            return

        if not stat.S_ISREG(st.st_mode):
            return
        if max_bytes is not None and st.st_size > max_bytes:
            skipped_large.append({"path": rel_posix, "size": st.st_size})
            return
        try:
            with open(abs_p, "rb") as tf:
                tf.read(1)
        except OSError as exc:
            warnings.append(f"unreadable file {rel_posix}: {exc}")
            return

        files_map[rel_posix] = (abs_p, stat.S_IMODE(st.st_mode), st.st_size, group)
        record_group(group)

    # 1. Shell QML/scripts directory
    if shell_path.exists():
        add_path(shell_path, shell_rel, "quickshell")

    # 2. Core illogical-impulse, Hyprland, Niri, Quickshell state
    ii_dir = home_path / ".config" / "illogical-impulse"
    if ii_dir.exists():
        add_path(ii_dir, ".config/illogical-impulse", "shell_config")

    hypr_dir = home_path / ".config" / "hypr"
    if hypr_dir.exists():
        add_path(hypr_dir, ".config/hypr", "hyprland")

    niri_dir = home_path / ".config" / "niri"
    if niri_dir.exists():
        add_path(niri_dir, ".config/niri", "niri")

    state_qs = home_path / ".local" / "state" / "quickshell"
    if state_qs.exists():
        add_path(state_qs, ".local/state/quickshell", "shell_state")

    # 3. Companion .config entries
    for entry in COMPANION_CONFIG_ENTRIES:
        p = home_path / ".config" / entry
        if p.exists() or os.path.islink(p):
            add_path(p, f".config/{entry}", "companion_configs")

    # 4. Companion .local/share entries
    for entry in COMPANION_SHARE_ENTRIES:
        p = home_path / ".local" / "share" / entry
        if p.exists() or os.path.islink(p):
            add_path(p, f".local/share/{entry}", "companion_share")

    # 5. Home dotfiles (only regular files or symlinks)
    for dot in HOME_DOTFILES:
        p = home_path / dot
        if os.path.islink(p) or p.is_file():
            add_path(p, dot, "dotfiles")

    # 6. Referenced wallpapers / avatar / stickers / banners / sounds from config.json & presets
    for category, rel_posix, abs_p in collect_referenced_assets(home_path):
        add_path(abs_p, rel_posix, category, max_bytes=MAX_ASSET_BYTES)

    ts = time.strftime("%Y-%m-%d_%H-%M-%S")
    base_name = f"FeatherQs-backup-{ts}"
    zip_path = output_dir / f"{base_name}.zip"
    suffix = 2
    while zip_path.exists():
        zip_path = output_dir / f"{base_name}-{suffix}.zip"
        suffix += 1

    created_at = time.strftime("%Y-%m-%dT%H:%M:%S%z")
    gsettings_snap = capture_gsettings()

    file_records = []
    used_archive_paths = set()
    symlink_records = [
        {"path": rel, "target": target}
        for rel, (target, _grp) in sorted(symlinks_map.items())
    ]

    def pick_archive_path(rel, grp):
        if grp in ("wallpapers", "avatars", "assets"):
            base = posixpath.basename(rel)
            stem, ext = posixpath.splitext(base)
            candidate = f"files/{grp}/{base}"
            idx = 2
            while candidate in used_archive_paths:
                candidate = f"files/{grp}/{stem}_{idx}{ext}"
                idx += 1
            used_archive_paths.add(candidate)
            return candidate
        candidate = f"files/configs/{rel}"
        used_archive_paths.add(candidate)
        return candidate

    tmp_fd, tmp_zip_str = tempfile.mkstemp(dir=str(output_dir), prefix=".tmp_backup_", suffix=".zip")
    os.close(tmp_fd)
    tmp_zip = Path(tmp_zip_str)

    try:
        with zipfile.ZipFile(tmp_zip, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
            for rel in sorted(files_map.keys()):
                abs_p, mode, size, grp = files_map[rel]
                archive_path = pick_archive_path(rel, grp)
                digest = sha256_file(abs_p)
                file_records.append({
                    "path": rel,
                    "archive_path": archive_path,
                    "sha256": digest,
                    "mode": mode,
                    "size": size,
                    "group": grp,
                })
                zi = zipfile.ZipInfo(filename=archive_path, date_time=time.localtime(os.stat(abs_p).st_mtime)[:6])
                zi.create_system = 3
                zi.external_attr = (stat.S_IFREG | mode) << 16
                zi.compress_type = zipfile.ZIP_DEFLATED
                with open(abs_p, "rb") as rf:
                    zf.writestr(zi, rf.read())

            manifest = {
                "version": 2,
                "created_at": created_at,
                "hostname": socket.gethostname(),
                "source_user": getpass.getuser(),
                "source_home": str(home_path),
                "shell_name": shell_name,
                "shell_dir_rel": shell_rel,
                "groups": groups,
                "gsettings": gsettings_snap,
                "files": file_records,
                "symlinks": symlink_records,
                "skipped_large_files": skipped_large,
                "warnings": warnings,
            }
            write_bytes_to_zip(zf, "manifest.json", (json.dumps(manifest, indent=2, ensure_ascii=False) + "\n").encode("utf-8"), 0o644)
            write_bytes_to_zip(zf, "restore.sh", build_restore_script().encode("utf-8"), 0o755)
            write_bytes_to_zip(zf, "README.txt", build_readme(zip_path.name, created_at, shell_name).encode("utf-8"), 0o644)

        with zipfile.ZipFile(tmp_zip, "r") as check_zf:
            bad = check_zf.testzip()
            if bad is not None:
                raise RuntimeError(f"ZIP integrity verification failed at {bad}")

        os.replace(tmp_zip, zip_path)
    except Exception:
        if tmp_zip.exists():
            try:
                tmp_zip.unlink()
            except OSError:
                pass
        raise

    print(
        json.dumps({
            "ok": True,
            "zip_path": str(zip_path),
            "zip_name": zip_path.name,
            "file_count": len(file_records),
            "symlink_count": len(symlink_records),
            "size_bytes": zip_path.stat().st_size,
            "groups": groups,
            "warnings": warnings,
        }, ensure_ascii=False),
        flush=True,
    )


if __name__ == "__main__":
    main()
