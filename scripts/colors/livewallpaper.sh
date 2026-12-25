#!/usr/bin/env bash
set -uo pipefail

MPV_SOCKET_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
MPV_SOCKET_PREFIX="$MPV_SOCKET_DIR/mpvpaper-"
FREEZE_PREFIX="$MPV_SOCKET_DIR/mpvpaper-freeze-"
MPVPAPER_FLAGS="-f"
VIDEO_OPTS="no-config no-audio no-terminal loop-file=inf hwdec=vaapi,auto-safe hwdec-threads=2 vd-lavc-threads=4 vd-lavc-dr=yes vd-lavc-fast=yes vd-lavc-skiploopfilter=nonref fbo-format=rgba8 gpu-dumb-mode=yes scale=bilinear cscale=bilinear dscale=bilinear interpolation=no framedrop=vo dither-depth=no deband=no correct-downscaling=no linear-downscaling=no sigmoid-upscaling=no panscan=1.0 video-scale-x=1.0 video-scale-y=1.0 video-align-x=0 video-align-y=0 load-scripts=no load-auto-profiles=no load-stats-overlay=no load-console=no load-commands=no load-context-menu=no load-positioning=no load-select=no ytdl=no no-osc no-osd-bar no-input-default-bindings no-sub cache=no demuxer-max-bytes=24MiB demuxer-max-back-bytes=16MiB stop-screensaver=no screenshot-format=jpg screenshot-jpeg-quality=80"

is_power_saver() {
    command -v powerprofilesctl &>/dev/null && [[ "$(powerprofilesctl get 2>/dev/null || true)" == "power-saver" ]]
}

stop_mpvpaper() {
    if pgrep -x mpvpaper >/dev/null 2>&1; then
        pkill -x mpvpaper 2>/dev/null || true
        local i
        for ((i = 0; i < 20; i++)); do
            pgrep -x mpvpaper >/dev/null 2>&1 || break
            sleep 0.02
        done
        if pgrep -x mpvpaper >/dev/null 2>&1; then
            pkill -x -9 mpvpaper 2>/dev/null || true
        fi
    fi
    rm -f "${MPV_SOCKET_PREFIX}"*.sock 2>/dev/null || true
}

list_monitors() {
    local mons=""
    if command -v hyprctl &>/dev/null && command -v jq &>/dev/null; then
        mons="$(hyprctl monitors -j 2>/dev/null | jq -r '.[].name' 2>/dev/null || true)"
    fi
    if [[ -z "$mons" ]] && command -v niri &>/dev/null && command -v jq &>/dev/null; then
        mons="$(niri msg -j outputs 2>/dev/null | jq -r 'keys[]' 2>/dev/null || true)"
    fi
    if [[ -z "$mons" ]]; then
        echo "ALL"
    else
        printf '%s\n' "$mons"
    fi
}

ipc_query_sock() {
    local sock="$1"
    local payload="$2"
    printf '%s\n' "$payload" | socat -T0.15 - UNIX-CONNECT:"$sock" 2>/dev/null | head -n 1 || true
}

send_ipc() {
    local payload="$1"
    local sent=1
    shopt -s nullglob
    local s
    for s in "${MPV_SOCKET_PREFIX}"*.sock; do
        [[ -S "$s" ]] || continue
        local reply
        reply="$(ipc_query_sock "$s" "$payload")"
        if [[ -n "$reply" ]]; then
            sent=0
        fi
    done
    return "$sent"
}

wait_for_sockets() {
    local -n _socks=$1
    local tries=80 # 80 * 25ms = 2.0s max
    local i s all_ok
    for ((i = 0; i < tries; i++)); do
        all_ok=1
        for s in "${_socks[@]}"; do
            if [[ ! -S "$s" ]]; then
                all_ok=0
                break
            fi
        done
        [[ "$all_ok" -eq 1 ]] && return 0
        sleep 0.025
    done
    return 1
}

cmd_start() {
    local video_path="${1:-}"
    shift || true
    local force=0
    local resume_at=""
    local start_paused=0
    local monitors_arg=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --force)
                force=1
                shift
                ;;
            --resume-at)
                resume_at="${2:-}"
                shift 2
                ;;
            --monitors)
                monitors_arg="${2:-}"
                shift 2
                ;;
            --paused)
                start_paused=1
                shift
                ;;
            *)
                shift
                ;;
        esac
    done

    if [[ -z "$video_path" || ! -f "$video_path" ]]; then
        echo "File not found: $video_path" >&2
        exit 1
    fi
    if ! command -v mpvpaper &>/dev/null; then
        echo "mpvpaper is not installed" >&2
        exit 1
    fi

    if [[ "$force" -eq 0 ]] && is_power_saver; then
        stop_mpvpaper
        echo "STOPPED_POWER_SAVER"
        exit 0
    fi

    stop_mpvpaper

    local want_resume=0
    if [[ -n "$resume_at" && ! "$resume_at" =~ ^0*(\.0*|\.0[0-4][0-9]*|\.00+[0-9]*|\.050*)?$ ]]; then
        want_resume=1
    fi

    local extra_opts=""
    if [[ "$want_resume" -eq 1 ]]; then
        extra_opts=" hr-seek=yes start=$resume_at"
    fi
    if [[ "$start_paused" -eq 1 ]]; then
        extra_opts="$extra_opts pause=yes"
    fi

    local monitors=()
    if [[ -n "$monitors_arg" ]]; then
        IFS=',' read -r -a monitors <<< "$monitors_arg"
    else
        while IFS= read -r monitor; do
            [[ -n "$monitor" ]] && monitors+=("$monitor")
        done < <(list_monitors)
    fi

    local socks=()
    local monitor sock
    for monitor in "${monitors[@]}"; do
        [[ -n "$monitor" ]] || continue
        sock="${MPV_SOCKET_PREFIX}${monitor}.sock"
        socks+=("$sock")
        # shellcheck disable=SC2086
        mpvpaper $MPVPAPER_FLAGS -o "$VIDEO_OPTS$extra_opts input-ipc-server=$sock" "$monitor" "$video_path" </dev/null >/dev/null 2>&1
    done

    if [[ "${#socks[@]}" -gt 0 ]]; then
        python3 - "$want_resume" "$start_paused" "${socks[@]}" <<'PY' || true
import json
import os
import socket
import sys
import time

want_resume = sys.argv[1] == "1"
start_paused = sys.argv[2] == "1"
socks = sys.argv[3:]

def connect_sock(path, deadline):
    while time.monotonic() < deadline:
        if os.path.exists(path):
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            try:
                s.connect(path)
                return s
            except (FileNotFoundError, ConnectionRefusedError, OSError):
                s.close()
        time.sleep(0.005)
    return None

class LineConn:
    def __init__(self, s):
        self.s = s
        self._buf = bytearray()

    def write(self, data):
        self.s.sendall(data)

    def readline(self):
        nl = self._buf.find(b"\n")
        if nl >= 0:
            line = bytes(self._buf[:nl + 1])
            del self._buf[:nl + 1]
            return line
        while True:
            chunk = self.s.recv(4096)
            if not chunk:
                if self._buf:
                    line = bytes(self._buf)
                    self._buf.clear()
                    return line
                return b""
            self._buf.extend(chunk)
            nl = self._buf.find(b"\n")
            if nl >= 0:
                line = bytes(self._buf[:nl + 1])
                del self._buf[:nl + 1]
                return line

    def close(self):
        try:
            self.s.close()
        except Exception:
            pass

conns = []
sock_deadline = time.monotonic() + 2.5
for sp in socks:
    s = connect_sock(sp, sock_deadline)
    if s is not None:
        conns.append((sp, s, LineConn(s)))

try:
    pt_at_ready = None
    is_paused = None

    for idx, (sp, s, f) in enumerate(conns):
        f.write(b'{"command":["observe_property",1,"vo-configured"]}\n')
        f.write(b'{"command":["observe_property",2,"seeking"]}\n')
        if idx == 0:
            f.write(b'{"command":["observe_property",3,"playback-time"]}\n')
            f.write(b'{"command":["observe_property",4,"pause"]}\n')
        vo_ok = False
        seeking = None
        wait_deadline = time.monotonic() + 4.0
        while time.monotonic() < wait_deadline:
            rem = wait_deadline - time.monotonic()
            if rem <= 0:
                break
            s.settimeout(min(rem, 0.25))
            try:
                line = f.readline()
            except socket.timeout:
                continue
            if not line:
                break
            try:
                msg = json.loads(line)
            except Exception:
                continue
            if msg.get("event") == "property-change":
                name = msg.get("name")
                data = msg.get("data")
                if name == "vo-configured":
                    vo_ok = bool(data)
                elif name == "seeking":
                    seeking = data
                elif idx == 0 and name == "playback-time":
                    pt_at_ready = data
                elif idx == 0 and name == "pause":
                    is_paused = data
                if vo_ok and seeking is False:
                    break

    if want_resume:
        for sp, s, f in conns:
            try:
                f.write(b'{"command":["set_property","start","none"],"request_id":99}\n')
                ack_deadline = time.monotonic() + 0.5
                while time.monotonic() < ack_deadline:
                    s.settimeout(max(0.05, ack_deadline - time.monotonic()))
                    line = f.readline()
                    if not line:
                        break
                    msg = json.loads(line)
                    if msg.get("event") == "property-change" and sp == conns[0][0]:
                        if msg.get("name") == "playback-time":
                            pt_at_ready = msg.get("data")
                        elif msg.get("name") == "pause":
                            is_paused = msg.get("data")
                    if msg.get("request_id") == 99:
                        break
            except Exception:
                pass

    # If mpvpaper somehow came up paused when we want active playback, explicitly unpause it.
    if conns and (not start_paused) and (is_paused is True):
        _, primary_s, primary_f = conns[0]
        try:
            primary_f.write(b'{"command":["set_property","pause",false],"request_id":98}\n')
            ack_deadline = time.monotonic() + 0.30
            while time.monotonic() < ack_deadline:
                rem = ack_deadline - time.monotonic()
                if rem <= 0:
                    break
                primary_s.settimeout(min(rem, 0.1))
                line = primary_f.readline()
                if not line:
                    break
                try:
                    msg = json.loads(line)
                except Exception:
                    continue
                if msg.get("event") == "property-change" and msg.get("name") == "playback-time":
                    pt_at_ready = msg.get("data")
                elif msg.get("event") == "property-change" and msg.get("name") == "pause":
                    is_paused = msg.get("data")
                if msg.get("request_id") == 98:
                    is_paused = False
                    break
        except Exception:
            pass

    # Confirm mpvpaper finished at least one EGL swap + Wayland frame callback before fading out freezeImage.
    if conns and (not start_paused) and (is_paused is not True):
        _, primary_s, primary_f = conns[0]
        first_pt = pt_at_ready
        present_deadline = time.monotonic() + 0.45
        while time.monotonic() < present_deadline:
            rem = present_deadline - time.monotonic()
            if rem <= 0:
                break
            primary_s.settimeout(min(rem, 0.1))
            try:
                line = primary_f.readline()
            except socket.timeout:
                break
            if not line:
                break
            try:
                msg = json.loads(line)
            except Exception:
                continue
            if msg.get("event") == "property-change":
                name = msg.get("name")
                data = msg.get("data")
                if name == "pause" and data is True:
                    is_paused = True
                    break
                if name == "playback-time" and data is not None:
                    if first_pt is None:
                        first_pt = data
                    elif data != first_pt:
                        break
        time.sleep(0.025)
    else:
        time.sleep(0.04)
finally:
    for sp, s, f in conns:
        try:
            f.close()
        except Exception:
            pass
        try:
            s.close()
        except Exception:
            pass
PY
    fi

    if [[ "$want_resume" -eq 1 ]]; then
        echo "RESUMED"
    elif [[ "$start_paused" -eq 1 ]]; then
        echo "STARTED_PAUSED"
    else
        echo "STARTED"
    fi
}

cmd_freeze_capture() {
    local out_jpg="${1:-}"
    local video_path="${2:-}"
    local pause_first="${3:-1}"
    [[ -n "$out_jpg" ]] || exit 1

    exec python3 - "$MPV_SOCKET_PREFIX" "$out_jpg" "$video_path" "$pause_first" <<'PY'
import glob
import json
import os
import shutil
import socket
import subprocess
import sys

prefix, out_jpg, video_path, pause_first = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4] == "1"
socks = sorted(p for p in glob.glob(prefix + "*.sock") if os.path.exists(p))
if not socks:
    sys.exit(1)

out_dir = os.path.dirname(out_jpg)
if out_dir:
    os.makedirs(out_dir, exist_ok=True)
tmp_path = f"{out_jpg}.{os.getpid()}.tmp.jpg"
try:
    os.unlink(tmp_path)
except OSError:
    pass

conns = []
time_pos = "0"
shot_ok = False
try:
    for sp in socks:
        try:
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.settimeout(0.5)
            s.connect(sp)
            conns.append((sp, s, s.makefile("rwb", buffering=0)))
        except OSError:
            try:
                s.close()
            except Exception:
                pass

    if not conns:
        sys.exit(1)

    # Lock exact frame on every output when freezing for lock/Power Saver; skip pausing for seamless wallpaper switches.
    # Pipeline pause + time-pos + screenshot-to-file on the primary socket in one write to avoid sequential IPC round-trips.
    _, primary_s, primary_f = conns[0]
    if pause_first:
        for idx, (sp, s, f) in enumerate(conns):
            if idx == 0:
                continue
            try:
                f.write(b'{"command":["set_property","pause",true],"request_id":1}\n')
            except Exception:
                pass

    pending = set()
    batch = []
    if pause_first:
        batch.append({"command": ["set_property", "pause", True], "request_id": 1})
        batch.append({"command": ["get_property", "time-pos"], "request_id": 2})
        pending.add(1)
        pending.add(2)
    batch.append({"command": ["screenshot-to-file", tmp_path, "video"], "request_id": 3})
    pending.add(3)

    try:
        primary_s.settimeout(2.5)
        primary_f.write(("".join(json.dumps(c) + "\n" for c in batch)).encode())
        while pending:
            line = primary_f.readline()
            if not line:
                break
            try:
                msg = json.loads(line)
            except Exception:
                continue
            rid = msg.get("request_id")
            if rid not in pending:
                continue
            pending.discard(rid)
            if rid == 2 and msg.get("error") == "success" and msg.get("data") is not None:
                try:
                    val = float(msg["data"])
                    if val >= 0:
                        time_pos = f"{val:.6f}".rstrip("0").rstrip(".") or "0"
                except (TypeError, ValueError):
                    pass
            elif rid == 3 and msg.get("error") == "success" and os.path.exists(tmp_path) and os.path.getsize(tmp_path) > 0:
                shot_ok = True
    except Exception:
        shot_ok = os.path.exists(tmp_path) and os.path.getsize(tmp_path) > 0

    if shot_ok:
        os.replace(tmp_path, out_jpg)
        print(f"FROZEN\t{time_pos}\t{out_jpg}")
        sys.exit(0)
finally:
    for _, s, f in conns:
        try:
            f.close()
        except Exception:
            pass
        try:
            s.close()
        except Exception:
            pass

# Fallback: extract exact frame with ffmpeg if screenshot-to-file did not produce a file
if video_path and os.path.isfile(video_path) and shutil.which("ffmpeg"):
    try:
        subprocess.run(
            ["ffmpeg", "-y", "-nostdin", "-loglevel", "error", "-ss", time_pos, "-i", video_path,
             "-frames:v", "1", "-q:v", "2", tmp_path],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=4.0
        )
    except Exception:
        pass

if os.path.exists(tmp_path) and os.path.getsize(tmp_path) > 0:
    os.replace(tmp_path, out_jpg)
    print(f"FROZEN\t{time_pos}\t{out_jpg}")
    sys.exit(0)

try:
    os.unlink(tmp_path)
except OSError:
    pass
print(f"TIME\t{time_pos}")
sys.exit(1)
PY
}

cmd_cleanup_freeze() {
    rm -f "${FREEZE_PREFIX}"*.jpg 2>/dev/null || true
}

cmd_switch_ipc() {
    local video_path="${1:-}"
    shift || true
    local resume_at=""
    local start_paused=0
    local monitors_arg=""

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --resume-at)
                resume_at="${2:-}"
                shift 2
                ;;
            --monitors)
                monitors_arg="${2:-}"
                shift 2
                ;;
            --paused)
                start_paused=1
                shift
                ;;
            *)
                shift
                ;;
        esac
    done

    if [[ -z "$video_path" || ! -f "$video_path" ]]; then
        echo "File not found: $video_path" >&2
        exit 1
    fi

    shopt -s nullglob
    local socks=()
    local s
    for s in "${MPV_SOCKET_PREFIX}"*.sock; do
        [[ -S "$s" ]] && socks+=("$s")
    done

    if [[ "${#socks[@]}" -eq 0 ]]; then
        local fallback_args=("$video_path" "--force")
        [[ -n "$monitors_arg" ]] && fallback_args+=("--monitors" "$monitors_arg")
        [[ -n "$resume_at" ]] && fallback_args+=("--resume-at" "$resume_at")
        [[ "$start_paused" -eq 1 ]] && fallback_args+=("--paused")
        cmd_start "${fallback_args[@]}"
        return $?
    fi

    local want_resume=0
    if [[ -n "$resume_at" && ! "$resume_at" =~ ^0*(\.0*|\.0[0-4][0-9]*|\.00+[0-9]*|\.050*)?$ ]]; then
        want_resume=1
    fi

    local py_rc=0
    python3 - "$video_path" "$want_resume" "$resume_at" "$start_paused" "${socks[@]}" <<'PY' || py_rc=$?
import json
import socket
import sys
import time

video_path = sys.argv[1]
want_resume = sys.argv[2] == "1"
resume_at = sys.argv[3]
start_paused = sys.argv[4] == "1"
socks = sys.argv[5:]

class LineConn:
    def __init__(self, s):
        self.s = s
        self._buf = bytearray()

    def write(self, data):
        self.s.sendall(data)

    def readline(self):
        nl = self._buf.find(b"\n")
        if nl >= 0:
            line = bytes(self._buf[:nl + 1])
            del self._buf[:nl + 1]
            return line
        while True:
            chunk = self.s.recv(4096)
            if not chunk:
                if self._buf:
                    line = bytes(self._buf)
                    self._buf.clear()
                    return line
                return b""
            self._buf.extend(chunk)
            nl = self._buf.find(b"\n")
            if nl >= 0:
                line = bytes(self._buf[:nl + 1])
                del self._buf[:nl + 1]
                return line

    def close(self):
        try:
            self.s.close()
        except Exception:
            pass

conns = []
for sp in socks:
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(0.5)
    try:
        s.connect(sp)
        conns.append((sp, s, LineConn(s)))
    except OSError:
        s.close()

if not conns:
    sys.exit(2)

try:
    for idx, (sp, s, f) in enumerate(conns):
        f.write(b'{"command":["observe_property",1,"vo-configured"]}\n')
        f.write(b'{"command":["observe_property",2,"seeking"]}\n')
        if idx == 0:
            f.write(b'{"command":["observe_property",3,"playback-time"]}\n')
        f.write((json.dumps({"command": ["set_property", "pause", bool(start_paused)]}) + "\n").encode())
        if want_resume:
            f.write(b'{"command":["set_property","hr-seek","yes"]}\n')
            f.write((json.dumps({"command": ["set_property", "start", resume_at]}) + "\n").encode())
        else:
            f.write(b'{"command":["set_property","start","none"]}\n')
        f.write((json.dumps({"command": ["loadfile", video_path, "replace"], "request_id": 77}) + "\n").encode())

        file_loaded = False
        vo_ok = True
        seeking = None
        first_pt = None
        deadline = time.monotonic() + 3.0
        while time.monotonic() < deadline:
            rem = deadline - time.monotonic()
            if rem <= 0:
                break
            s.settimeout(min(rem, 0.15))
            try:
                line = f.readline()
            except socket.timeout:
                continue
            if not line:
                break
            try:
                msg = json.loads(line)
            except Exception:
                continue
            ev = msg.get("event")
            if ev == "file-loaded":
                file_loaded = True
            elif ev == "property-change":
                name = msg.get("name")
                data = msg.get("data")
                if name == "vo-configured":
                    vo_ok = bool(data)
                elif name == "seeking":
                    seeking = data
                elif idx == 0 and name == "playback-time" and data is not None and first_pt is None:
                    first_pt = data
            if file_loaded and vo_ok and (seeking is False or (not want_resume and seeking is None)):
                break

        f.write(b'{"command":["set_property","start","none"]}\n')

    if not start_paused:
        _, primary_s, primary_f = conns[0]
        pt0 = None
        dl = time.monotonic() + 0.35
        while time.monotonic() < dl:
            primary_s.settimeout(max(0.04, dl - time.monotonic()))
            try:
                line = primary_f.readline()
            except socket.timeout:
                break
            if not line:
                break
            try:
                msg = json.loads(line)
            except Exception:
                continue
            if msg.get("event") == "property-change" and msg.get("name") == "playback-time":
                d = msg.get("data")
                if d is not None:
                    if pt0 is None:
                        pt0 = d
                    elif d != pt0:
                        break
        time.sleep(0.01)
finally:
    for sp, s, f in conns:
        try:
            f.close()
        except Exception:
            pass
        try:
            s.close()
        except Exception:
            pass

print("STARTED_PAUSED" if start_paused else "STARTED")
PY
    if [[ "$py_rc" -eq 2 ]]; then
        local fallback_args=("$video_path" "--force")
        [[ -n "$monitors_arg" ]] && fallback_args+=("--monitors" "$monitors_arg")
        [[ -n "$resume_at" ]] && fallback_args+=("--resume-at" "$resume_at")
        [[ "$start_paused" -eq 1 ]] && fallback_args+=("--paused")
        cmd_start "${fallback_args[@]}"
        return $?
    elif [[ "$py_rc" -ne 0 ]]; then
        exit "$py_rc"
    fi
}

cmd_seek_paused() {
    local target_sec="${1:-0}"
    shopt -s nullglob
    local socks=()
    local s
    for s in "${MPV_SOCKET_PREFIX}"*.sock; do
        [[ -S "$s" ]] && socks+=("$s")
    done
    [[ "${#socks[@]}" -gt 0 ]] || return 1

    python3 - "$target_sec" "${socks[@]}" <<'PY'
import json
import socket
import sys
import time

target_sec = float(sys.argv[1])
socks = sys.argv[2:]
conns = []
for sp in socks:
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(0.2)
    try:
        s.connect(sp)
        conns.append((s, s.makefile("rwb", buffering=0)))
    except OSError:
        s.close()

if not conns:
    sys.exit(1)

try:
    for idx, (s, f) in enumerate(conns):
        f.write(b'{"command":["set_property","pause",true]}\n')
        if idx == 0:
            f.write(b'{"command":["observe_property",2,"seeking"]}\n')
        f.write((json.dumps({"command": ["seek", target_sec, "absolute+exact"], "request_id": 88}) + "\n").encode())

    primary_s, primary_f = conns[0]
    saw_ack = False
    seeking = None
    deadline = time.monotonic() + 1.2
    while time.monotonic() < deadline:
        rem = deadline - time.monotonic()
        if rem <= 0:
            break
        primary_s.settimeout(min(rem, 0.08))
        try:
            line = primary_f.readline()
        except socket.timeout:
            continue
        if not line:
            break
        try:
            msg = json.loads(line)
        except Exception:
            continue
        if msg.get("request_id") == 88:
            saw_ack = True
        elif msg.get("event") == "property-change" and msg.get("name") == "seeking":
            seeking = msg.get("data")
        if saw_ack and seeking is False:
            break
finally:
    for s, f in conns:
        try:
            f.close()
        except Exception:
            pass
        try:
            s.close()
        except Exception:
            pass

print("STARTED_PAUSED")
PY
}

cmd_resume_sync() {
    shopt -s nullglob
    local socks=()
    local s
    for s in "${MPV_SOCKET_PREFIX}"*.sock; do
        [[ -S "$s" ]] && socks+=("$s")
    done
    [[ "${#socks[@]}" -gt 0 ]] || return 1

    python3 - "${socks[@]}" <<'PY'
import json
import socket
import sys
import time

socks = sys.argv[1:]
conns = []
for sp in socks:
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(0.15)
    try:
        s.connect(sp)
        conns.append((s, s.makefile("rwb", buffering=0)))
    except OSError:
        s.close()

if not conns:
    sys.exit(1)

try:
    for idx, (s, f) in enumerate(conns):
        if idx == 0:
            f.write(b'{"command":["observe_property",1,"playback-time"]}\n')
        f.write(b'{"command":["set_property","pause",false],"request_id":10}\n')

    primary_s, primary_f = conns[0]
    pt0 = None
    deadline = time.monotonic() + 0.18
    while time.monotonic() < deadline:
        rem = deadline - time.monotonic()
        if rem <= 0:
            break
        primary_s.settimeout(min(rem, 0.05))
        try:
            line = primary_f.readline()
        except socket.timeout:
            continue
        if not line:
            break
        try:
            msg = json.loads(line)
        except Exception:
            continue
        if msg.get("event") == "property-change" and msg.get("name") == "playback-time":
            d = msg.get("data")
            if d is not None:
                if pt0 is None:
                    pt0 = d
                elif d != pt0:
                    break
    time.sleep(0.01)
finally:
    for s, f in conns:
        try:
            f.close()
        except Exception:
            pass
        try:
            s.close()
        except Exception:
            pass
PY
}

cmd_probe() {
    pgrep -x mpvpaper >/dev/null 2>&1 || exit 0
    shopt -s nullglob
    local s
    for s in "${MPV_SOCKET_PREFIX}"*.sock; do
        [[ -S "$s" ]] || continue
        local reply
        reply="$(ipc_query_sock "$s" '{"command":["get_property","pause"]}')"
        if [[ -n "$reply" ]]; then
            printf '%s\n' "$reply"
            exit 0
        fi
    done
    exit 0
}

case "${1:-}" in
    start)
        shift
        cmd_start "$@"
        ;;
    switch-ipc)
        shift
        cmd_switch_ipc "$@"
        ;;
    stop)
        stop_mpvpaper
        ;;
    pause)
        send_ipc '{"command":["set_property","pause",true]}'
        ;;
    resume)
        send_ipc '{"command":["set_property","pause",false]}'
        ;;
    seek-paused)
        shift
        cmd_seek_paused "${1:-0}"
        ;;
    resume-sync)
        cmd_resume_sync
        ;;
    freeze-capture)
        shift
        cmd_freeze_capture "${1:-}" "${2:-}" 1
        ;;
    switch-capture)
        shift
        cmd_freeze_capture "${1:-}" "${2:-}" 0
        ;;
    cleanup-freeze)
        cmd_cleanup_freeze
        ;;
    probe)
        cmd_probe
        ;;
    *)
        echo "Usage: $0 {start <path> [--force] [--resume-at <sec>] [--monitors <m1,m2>] [--paused]|switch-ipc <path> [--resume-at <sec>] [--monitors <m1,m2>] [--paused]|stop|pause|resume|freeze-capture <out.jpg> [video]|switch-capture <out.jpg> [video]|cleanup-freeze|probe}" >&2
        exit 2
        ;;
esac
