#!/usr/bin/env python3
"""Perceptually eased hardware backlight + Hyprsunset gamma fader for OLED sleep transitions."""

import argparse
import glob
import json
import os
import re
import signal
import socket
import subprocess
import sys
import tempfile
import time


PREFERRED_BACKLIGHT_PREFIXES = ("intel_backlight", "amdgpu_bl", "nvidia_")
LOG_PATH = "/tmp/quickshell-sleep.log"
_socket_broken = False


def log_diag(msg):
    try:
        mode = "w" if (os.path.exists(LOG_PATH) and os.path.getsize(LOG_PATH) > 131072) else "a"
        with open(LOG_PATH, mode, encoding="utf-8") as f:
            ts = time.strftime("%Y-%m-%d %H:%M:%S")
            f.write(f"[{ts}] [fade] {msg}\n")
    except OSError:
        pass


def handle_sig(signum, frame):
    sys.exit(0)


signal.signal(signal.SIGTERM, handle_sig)
signal.signal(signal.SIGINT, handle_sig)


def discover_backlight():
    # First try brightnessctl machine-readable output so we match the exact active backlight device
    try:
        m_list = subprocess.run(
            ["brightnessctl", "--class", "backlight", "-m"],
            capture_output=True, text=True, timeout=0.6, check=False
        )
        if m_list.returncode == 0:
            for line in m_list.stdout.splitlines():
                parts = [p.strip() for p in line.split(",")]
                if len(parts) >= 5 and parts[1] == "backlight":
                    dev_name = parts[0]
                    cur_raw = int(parts[2])
                    max_raw = int(parts[4])
                    if max_raw > 0:
                        b_path = f"/sys/class/backlight/{dev_name}/brightness"
                        writable = os.path.exists(b_path) and os.access(b_path, os.W_OK)
                        return {
                            "device_name": dev_name,
                            "sysfs_dir": f"/sys/class/backlight/{dev_name}",
                            "brightness_path": b_path if os.path.exists(b_path) else "",
                            "writable": writable,
                            "cur_raw": max(0, min(max_raw, cur_raw)),
                            "max_raw": max_raw,
                        }
    except Exception:
        pass

    candidates = sorted(glob.glob("/sys/class/backlight/*"))
    ordered = []
    for prefix in PREFERRED_BACKLIGHT_PREFIXES:
        for path in candidates:
            if os.path.basename(path).startswith(prefix) and path not in ordered:
                ordered.append(path)
    for path in candidates:
        if path not in ordered:
            ordered.append(path)

    for dev in ordered:
        b_path = os.path.join(dev, "brightness")
        m_path = os.path.join(dev, "max_brightness")
        try:
            with open(m_path, "r", encoding="utf-8") as mf:
                max_raw = int(mf.read().strip())
            if max_raw <= 0:
                continue
            with open(b_path, "r", encoding="utf-8") as bf:
                cur_raw = int(bf.read().strip())
            return {
                "device_name": os.path.basename(dev),
                "sysfs_dir": dev,
                "brightness_path": b_path,
                "writable": os.access(b_path, os.W_OK),
                "cur_raw": max(0, min(max_raw, cur_raw)),
                "max_raw": max_raw,
            }
        except OSError:
            continue
        except ValueError:
            continue

    # Fallback via brightnessctl g/m
    try:
        g_res = subprocess.run(
            ["brightnessctl", "--class", "backlight", "g"],
            capture_output=True, text=True, timeout=0.6, check=False
        )
        m_res = subprocess.run(
            ["brightnessctl", "--class", "backlight", "m"],
            capture_output=True, text=True, timeout=0.6, check=False
        )
        cur_raw = int(g_res.stdout.strip())
        max_raw = int(m_res.stdout.strip())
        if max_raw > 0:
            return {
                "device_name": "",
                "sysfs_dir": "",
                "brightness_path": "",
                "writable": False,
                "cur_raw": max(0, min(max_raw, cur_raw)),
                "max_raw": max_raw,
            }
    except Exception:
        pass
    return None


def write_backlight_raw(bl_info, raw_val, last_holder):
    if bl_info is None:
        return
    raw_val = max(0, min(bl_info["max_raw"], int(round(raw_val))))
    if last_holder[0] == raw_val:
        return
    last_holder[0] = raw_val

    if bl_info["writable"] and bl_info["brightness_path"]:
        try:
            with open(bl_info["brightness_path"], "w", encoding="utf-8") as bf:
                bf.write(str(raw_val))
            return
        except OSError:
            bl_info["writable"] = False

    cmd = ["brightnessctl"]
    if bl_info.get("device_name"):
        cmd.extend(["-d", bl_info["device_name"]])
    else:
        cmd.extend(["--class", "backlight"])
    cmd.extend(["s", str(raw_val), "--quiet"])
    try:
        subprocess.run(cmd, capture_output=True, timeout=0.5, check=False)
    except Exception:
        pass


def find_hyprsunset_sockets():
    xdg = os.environ.get("XDG_RUNTIME_DIR", "")
    his = os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", "")
    user = os.environ.get("USER", "")
    paths = []
    if xdg and his:
        paths.append(os.path.join(xdg, "hypr", his, ".hyprsunset.sock"))
        paths.append(os.path.join(xdg, "hypr", his, "hyprsunset", ".socket.sock"))
    if user:
        paths.append(os.path.join("/tmp/hypr", user, "hyprsunset", ".socket.sock"))
    return [p for p in paths if p and os.path.exists(p)]


def is_valid_hyprsunset_reply(cmd, data):
    if not data:
        return False
    low = data.strip().lower()
    if cmd.startswith("gamma "):
        return low == "ok"
    if cmd == "gamma":
        return re.match(r"^[0-9]+(?:\.[0-9]+)?$", data.strip()) is not None
    return low == "ok"


def send_hyprsunset(cmd, compositor):
    global _socket_broken
    if compositor == "niri":
        return None
    if not _socket_broken:
        for sock_path in find_hyprsunset_sockets():
            try:
                with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
                    s.settimeout(0.15)
                    s.connect(sock_path)
                    s.sendall(cmd.encode("utf-8"))
                    data = s.recv(256).decode("utf-8", errors="ignore").strip()
                    if is_valid_hyprsunset_reply(cmd, data):
                        return data
                    _socket_broken = True
                    log_diag(f"Invalid socket reply for '{cmd}': {data!r}; falling back to hyprctl")
                    break
            except OSError:
                continue

    try:
        res = subprocess.run(
            ["hyprctl", "hyprsunset", *cmd.split()],
            capture_output=True, text=True, timeout=0.4, check=False
        )
        if res.returncode == 0:
            return res.stdout.strip()
    except Exception:
        pass
    return None


def ensure_hyprsunset_running(compositor):
    if compositor == "niri":
        return False
    if send_hyprsunset("gamma", compositor) is not None:
        return True
    try:
        pid_res = subprocess.run(["pidof", "hyprsunset"], capture_output=True, timeout=0.3, check=False)
        if pid_res.returncode != 0:
            subprocess.Popen(
                ["hyprsunset"],
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
    except Exception:
        return False

    deadline = time.monotonic() + 0.2
    while time.monotonic() < deadline:
        if send_hyprsunset("gamma", compositor) is not None:
            return True
        time.sleep(0.025)
    return send_hyprsunset("gamma", compositor) is not None


def query_gamma(compositor, fallback_gamma):
    fb = max(1, min(100, int(round(fallback_gamma))))
    if compositor == "niri":
        return fb
    resp = send_hyprsunset("gamma", compositor)
    if not resp:
        return fb
    m = re.search(r"([0-9]+(?:\.[0-9]+)?)", resp)
    if not m:
        return fb
    try:
        val = int(round(float(m.group(1))))
        if val <= 0:
            return fb
        return max(1, min(100, val))
    except ValueError:
        return fb


def set_gamma_int(compositor, val, last_holder):
    if compositor == "niri":
        return
    g = max(0, min(100, int(round(val))))
    if last_holder[0] == g:
        return
    last_holder[0] = g
    send_hyprsunset(f"gamma {g}", compositor)


def save_state_atomic(state_file, state):
    parent = os.path.dirname(os.path.abspath(state_file)) or "/tmp"
    os.makedirs(parent, exist_ok=True)
    tmp_path = None
    try:
        with tempfile.NamedTemporaryFile(mode="w", dir=parent, delete=False, encoding="utf-8") as tf:
            json.dump(state, tf)
            tf.flush()
            os.fsync(tf.fileno())
            tmp_path = tf.name
        os.replace(tmp_path, state_file)
    except Exception:
        if tmp_path and os.path.exists(tmp_path):
            try:
                os.remove(tmp_path)
            except OSError:
                pass


def load_state(state_file):
    try:
        with open(state_file, "r", encoding="utf-8") as f:
            data = json.load(f)
        if isinstance(data, dict):
            return data
    except Exception:
        pass
    return None


def remove_state(state_file):
    try:
        if os.path.exists(state_file):
            os.remove(state_file)
    except OSError:
        pass


def smoothstep(t):
    return t * t * (3.0 - 2.0 * t)


def ease_out_cubic(t):
    inv = 1.0 - t
    return 1.0 - inv * inv * inv


def run_fade_loop(duration_ms, frame_interval_s, callback):
    if duration_ms <= 0:
        callback(1.0)
        return
    start = time.monotonic()
    duration_s = duration_ms / 1000.0
    while True:
        now = time.monotonic()
        t = (now - start) / duration_s
        if t >= 1.0:
            callback(1.0)
            break
        callback(max(0.0, t))
        elapsed_step = time.monotonic() - now
        sleep_s = frame_interval_s - elapsed_step
        if sleep_s > 0.001:
            time.sleep(sleep_s)


def mode_out(args):
    t0 = time.monotonic()
    bl = discover_backlight()
    saved_raw = bl["cur_raw"] if bl else 0
    max_raw = bl["max_raw"] if bl else 100
    saved_brightness = (saved_raw / max_raw) if (bl and max_raw > 0) else 1.0

    ensure_hyprsunset_running(args.compositor)
    saved_gamma = query_gamma(args.compositor, args.start_gamma)

    state = {
        "saved_raw": saved_raw,
        "max_raw": max_raw,
        "saved_brightness": round(saved_brightness, 6),
        "saved_gamma": saved_gamma,
        "device_name": bl.get("device_name", "") if bl else "",
        "brightness_path": bl["brightness_path"] if bl else "",
        "timestamp": time.time(),
    }
    save_state_atomic(args.state_file, state)

    min_raw = 1 if saved_raw >= 1 else 0
    last_bl = [saved_raw]
    b_dur = 0
    print("PHASE brightness", flush=True)
    if bl and saved_raw > min_raw:
        ratio = max(0.01, saved_raw / max_raw)
        b_dur = max(90, int(round(args.brightness_ms * min(1.0, ratio ** 0.55))))
        span_raw = saved_raw - min_raw

        def step_bl_out(t):
            s = smoothstep(t)
            frac = (1.0 - s) ** 1.8
            write_backlight_raw(bl, min_raw + span_raw * frac, last_bl)

        run_fade_loop(b_dur, 0.016, step_bl_out)
        last_bl[0] = None
        write_backlight_raw(bl, min_raw, last_bl)

    last_gamma = [saved_gamma]
    g_dur = 0
    print("PHASE gamma", flush=True)
    if args.compositor != "niri" and saved_gamma > 0:
        g_dur = max(100, int(round(args.gamma_ms * ((saved_gamma / 100.0) ** 0.6))))

        def step_gamma_out(t):
            s = smoothstep(t)
            frac = (1.0 - s) ** 1.45
            set_gamma_int(args.compositor, saved_gamma * frac, last_gamma)

        run_fade_loop(g_dur, 0.014, step_gamma_out)
        last_gamma[0] = None
        set_gamma_int(args.compositor, 0, last_gamma)

    total_ms = int(round((time.monotonic() - t0) * 1000))
    dev_label = bl.get("device_name", "none") if bl else "none"
    log_diag(
        f"mode=out dev={dev_label} raw={saved_raw}/{max_raw}-> {min_raw} ({b_dur}ms) "
        f"gamma={saved_gamma}->0 ({g_dur}ms) total={total_ms}ms sock_broken={_socket_broken}"
    )

    print(
        json.dumps({
            "mode": "out",
            "saved_gamma": saved_gamma,
            "saved_brightness": round(saved_brightness, 6),
            "saved_raw": saved_raw,
            "max_raw": max_raw,
        }),
        flush=True,
    )


def resolve_restore_targets(args, bl):
    state = load_state(args.state_file)
    if state is None:
        return None
    max_raw = int(state.get("max_raw") or (bl["max_raw"] if bl else 100) or 100)
    saved_raw = int(state.get("saved_raw") if state.get("saved_raw") is not None else max_raw)
    saved_raw = max(1 if max_raw > 1 else 0, min(max_raw, saved_raw))
    saved_gamma = int(state.get("saved_gamma") if state.get("saved_gamma") is not None else 100)
    saved_gamma = max(1, min(100, saved_gamma))
    saved_brightness = float(state.get("saved_brightness") if state.get("saved_brightness") is not None else (saved_raw / max_raw))
    saved_brightness = max(0.0, min(1.0, saved_brightness))
    return {
        "saved_raw": saved_raw,
        "max_raw": max_raw,
        "saved_gamma": saved_gamma,
        "saved_brightness": saved_brightness,
    }


def mode_in(args):
    t0 = time.monotonic()
    bl = discover_backlight()
    targets = resolve_restore_targets(args, bl)
    if targets is None:
        print(json.dumps({"restored": False}), flush=True)
        return

    saved_gamma = targets["saved_gamma"]
    saved_raw = targets["saved_raw"]
    max_raw = targets["max_raw"]
    saved_brightness = targets["saved_brightness"]

    # Step 1: Bloom Hyprsunset gamma 0 -> saved_gamma first so image appears gently
    last_gamma = [None]
    g_dur = 0
    if args.compositor != "niri":
        g_dur = max(80, int(args.gamma_ms))

        def step_gamma_in(t):
            eo = ease_out_cubic(t)
            frac = eo ** 1.25
            set_gamma_int(args.compositor, saved_gamma * frac, last_gamma)

        run_fade_loop(g_dur, 0.014, step_gamma_in)
        last_gamma[0] = None
        set_gamma_int(args.compositor, saved_gamma, last_gamma)

    # Step 2: Restore hardware backlight min_raw -> saved_raw smoothly
    b_dur = 0
    if bl:
        cur_raw = bl["cur_raw"]
        start_raw = cur_raw if cur_raw < saved_raw else min(1, saved_raw)
        if start_raw < saved_raw:
            b_dur = max(80, int(args.brightness_ms))
            span = saved_raw - start_raw
            last_bl = [None]

            def step_bl_in(t):
                eo = ease_out_cubic(t)
                frac = eo ** 1.7
                write_backlight_raw(bl, start_raw + span * frac, last_bl)

            run_fade_loop(b_dur, 0.016, step_bl_in)
            last_bl[0] = None
        else:
            last_bl = [None]
        write_backlight_raw(bl, saved_raw, last_bl)

    total_ms = int(round((time.monotonic() - t0) * 1000))
    dev_label = bl.get("device_name", "none") if bl else "none"
    log_diag(
        f"mode=in dev={dev_label} gamma=0->{saved_gamma} ({g_dur}ms) "
        f"raw->{saved_raw}/{max_raw} ({b_dur}ms) total={total_ms}ms"
    )

    remove_state(args.state_file)
    print(
        json.dumps({
            "restored": True,
            "gamma": saved_gamma,
            "brightness": round(saved_brightness, 6),
            "raw": saved_raw,
            "max_raw": max_raw,
        }),
        flush=True,
    )


def mode_restore_immediate(args):
    bl = discover_backlight()
    targets = resolve_restore_targets(args, bl)
    if targets is None:
        print(json.dumps({"restored": False}), flush=True)
        return

    if args.compositor != "niri":
        last_gamma = [None]
        set_gamma_int(args.compositor, targets["saved_gamma"], last_gamma)

    if bl:
        last_bl = [None]
        write_backlight_raw(bl, targets["saved_raw"], last_bl)

    remove_state(args.state_file)
    print(
        json.dumps({
            "restored": True,
            "gamma": targets["saved_gamma"],
            "brightness": round(targets["saved_brightness"], 6),
        }),
        flush=True,
    )


def main():
    parser = argparse.ArgumentParser(description="OLED sleep brightness/gamma transition helper")
    parser.add_argument("--mode", required=True, choices=("out", "in", "restore-immediate"))
    parser.add_argument("--state-file", default="/tmp/quickshell-sleep-state.json")
    parser.add_argument("--start-gamma", type=int, default=100)
    parser.add_argument("--brightness-ms", type=int, default=380)
    parser.add_argument("--gamma-ms", type=int, default=440)
    parser.add_argument("--compositor", default="hyprland")
    args = parser.parse_args()

    if args.mode == "out":
        mode_out(args)
    elif args.mode == "in":
        mode_in(args)
    else:
        mode_restore_immediate(args)


if __name__ == "__main__":
    main()
