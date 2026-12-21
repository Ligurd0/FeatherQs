#!/usr/bin/env python3
"""Hold a systemd-logind delay sleep inhibitor and stream PrepareForSleep events."""

import ctypes
import ctypes.util
import os
import select
import signal
import subprocess
import sys
import time

LOG_PATH = "/tmp/quickshell-sleep.log"


def log_msg(msg):
    try:
        if os.path.exists(LOG_PATH) and os.path.getsize(LOG_PATH) > 131072:
            mode = "w"
        else:
            mode = "a"
        with open(LOG_PATH, mode, encoding="utf-8") as f:
            ts = time.strftime("%Y-%m-%d %H:%M:%S")
            f.write(f"[{ts}] [inhibitor] {msg}\n")
    except OSError:
        pass


def emit(line):
    try:
        sys.stdout.write(line + "\n")
        sys.stdout.flush()
    except OSError:
        pass


def run_sdbus_backend():
    lib_name = ctypes.util.find_library("systemd") or "libsystemd.so.0"
    lib = ctypes.CDLL(lib_name)

    lib.sd_bus_open_system.argtypes = [ctypes.POINTER(ctypes.c_void_p)]
    lib.sd_bus_open_system.restype = ctypes.c_int

    lib.sd_bus_message_new_method_call.argtypes = [
        ctypes.c_void_p,
        ctypes.POINTER(ctypes.c_void_p),
        ctypes.c_char_p,
        ctypes.c_char_p,
        ctypes.c_char_p,
        ctypes.c_char_p,
    ]
    lib.sd_bus_message_new_method_call.restype = ctypes.c_int

    lib.sd_bus_message_append_basic.argtypes = [ctypes.c_void_p, ctypes.c_char, ctypes.c_char_p]
    lib.sd_bus_message_append_basic.restype = ctypes.c_int

    lib.sd_bus_call.argtypes = [
        ctypes.c_void_p,
        ctypes.c_void_p,
        ctypes.c_uint64,
        ctypes.c_void_p,
        ctypes.POINTER(ctypes.c_void_p),
    ]
    lib.sd_bus_call.restype = ctypes.c_int

    lib.sd_bus_message_read_basic.argtypes = [ctypes.c_void_p, ctypes.c_char, ctypes.c_void_p]
    lib.sd_bus_message_read_basic.restype = ctypes.c_int

    lib.sd_bus_message_unref.argtypes = [ctypes.c_void_p]
    lib.sd_bus_message_unref.restype = ctypes.c_void_p

    match_cb_type = ctypes.CFUNCTYPE(ctypes.c_int, ctypes.c_void_p, ctypes.c_void_p, ctypes.c_void_p)
    lib.sd_bus_match_signal.argtypes = [
        ctypes.c_void_p,
        ctypes.POINTER(ctypes.c_void_p),
        ctypes.c_char_p,
        ctypes.c_char_p,
        ctypes.c_char_p,
        ctypes.c_char_p,
        match_cb_type,
        ctypes.c_void_p,
    ]
    lib.sd_bus_match_signal.restype = ctypes.c_int

    lib.sd_bus_get_fd.argtypes = [ctypes.c_void_p]
    lib.sd_bus_get_fd.restype = ctypes.c_int

    lib.sd_bus_process.argtypes = [ctypes.c_void_p, ctypes.POINTER(ctypes.c_void_p)]
    lib.sd_bus_process.restype = ctypes.c_int

    lib.sd_bus_flush.argtypes = [ctypes.c_void_p]
    lib.sd_bus_flush.restype = ctypes.c_int

    lib.sd_bus_unref.argtypes = [ctypes.c_void_p]
    lib.sd_bus_unref.restype = ctypes.c_void_p

    bus = ctypes.c_void_p()
    r = lib.sd_bus_open_system(ctypes.byref(bus))
    if r < 0 or not bus.value:
        raise RuntimeError(f"sd_bus_open_system failed: {r}")

    state = {
        "lock_fd": None,
        "release_deadline": None,
        "running": True,
    }

    def acquire_lock():
        if state["lock_fd"] is not None:
            return True
        req = ctypes.c_void_p()
        reply = ctypes.c_void_p()
        try:
            rc = lib.sd_bus_message_new_method_call(
                bus,
                ctypes.byref(req),
                b"org.freedesktop.login1",
                b"/org/freedesktop/login1",
                b"org.freedesktop.login1.Manager",
                b"Inhibit",
            )
            if rc < 0:
                log_msg(f"sd_bus_message_new_method_call failed: {rc}")
                return False
            for val in (b"sleep", b"Quickshell", b"Smooth OLED sleep transition", b"delay"):
                rc = lib.sd_bus_message_append_basic(req, b"s", val)
                if rc < 0:
                    log_msg(f"sd_bus_message_append_basic failed: {rc}")
                    return False
            rc = lib.sd_bus_call(bus, req, 2000000, None, ctypes.byref(reply))
            if rc < 0 or not reply.value:
                log_msg(f"Inhibit call failed: {rc}")
                return False
            fd_val = ctypes.c_int(-1)
            rc = lib.sd_bus_message_read_basic(reply, b"h", ctypes.byref(fd_val))
            if rc < 0 or fd_val.value < 0:
                log_msg(f"Inhibit read fd failed: {rc}, fd={fd_val.value}")
                return False
            state["lock_fd"] = os.dup(fd_val.value)
            log_msg(f"Delay inhibitor acquired via sd-bus (fd={state['lock_fd']})")
            return True
        finally:
            if reply.value:
                lib.sd_bus_message_unref(reply)
            if req.value:
                lib.sd_bus_message_unref(req)

    def release_lock(reason="requested"):
        fd = state["lock_fd"]
        state["release_deadline"] = None
        if fd is not None:
            state["lock_fd"] = None
            try:
                os.close(fd)
            except OSError:
                pass
            log_msg(f"Delay inhibitor released ({reason})")

    def on_prepare_for_sleep(msg, userdata, ret_err):
        sleeping = ctypes.c_int(0)
        rc = lib.sd_bus_message_read_basic(msg, b"b", ctypes.byref(sleeping))
        if rc >= 0:
            if sleeping.value:
                if state["lock_fd"] is not None:
                    state["release_deadline"] = time.monotonic() + 3.5
                log_msg("Signal PrepareForSleep(true)")
                emit("PREPARE_SLEEP")
            else:
                state["release_deadline"] = None
                log_msg("Signal PrepareForSleep(false)")
                acquire_lock()
                emit("WAKE_SLEEP")
        return 0

    cb = match_cb_type(on_prepare_for_sleep)
    slot = ctypes.c_void_p()
    rc = lib.sd_bus_match_signal(
        bus,
        ctypes.byref(slot),
        b"org.freedesktop.login1",
        b"/org/freedesktop/login1",
        b"org.freedesktop.login1.Manager",
        b"PrepareForSleep",
        cb,
        None,
    )
    if rc < 0:
        lib.sd_bus_unref(bus)
        raise RuntimeError(f"sd_bus_match_signal failed: {rc}")

    acquire_lock()
    lib.sd_bus_flush(bus)
    emit("INHIBITOR_READY")

    def handle_sig(signum, frame):
        state["running"] = False

    signal.signal(signal.SIGTERM, handle_sig)
    signal.signal(signal.SIGINT, handle_sig)

    bus_fd = lib.sd_bus_get_fd(bus)
    stdin_fd = sys.stdin.fileno()
    stdin_buf = b""

    try:
        while state["running"]:
            while lib.sd_bus_process(bus, None) > 0:
                pass

            timeout = None
            if state["release_deadline"] is not None:
                rem = state["release_deadline"] - time.monotonic()
                if rem <= 0:
                    release_lock("failsafe timeout")
                    timeout = None
                else:
                    timeout = max(0.05, rem)

            rlist = [bus_fd]
            if stdin_fd is not None:
                rlist.append(stdin_fd)
            try:
                readable, _, _ = select.select(rlist, [], [], timeout)
            except InterruptedError:
                continue

            if not readable and state["release_deadline"] is not None:
                if time.monotonic() >= state["release_deadline"]:
                    release_lock("failsafe timeout")
                continue

            if bus_fd in readable:
                while lib.sd_bus_process(bus, None) > 0:
                    pass

            if stdin_fd is not None and stdin_fd in readable:
                chunk = os.read(stdin_fd, 4096)
                if not chunk:
                    state["running"] = False
                    break
                stdin_buf += chunk
                while b"\n" in stdin_buf:
                    raw_line, stdin_buf = stdin_buf.split(b"\n", 1)
                    cmd = raw_line.decode("utf-8", errors="ignore").strip().upper()
                    if cmd == "RELEASE":
                        release_lock("qml RELEASE")
                    elif cmd == "REACQUIRE":
                        acquire_lock()
    finally:
        release_lock("shutdown")
        if bus.value:
            lib.sd_bus_unref(bus)


def run_gio_backend():
    import gi
    gi.require_version("Gio", "2.0")
    gi.require_version("GLib", "2.0")
    from gi.repository import Gio, GLib, GObject

    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
    state = {"lock_fd": None, "failsafe_id": 0}
    loop = GLib.MainLoop()

    def release_lock(reason="requested"):
        if state["failsafe_id"]:
            GLib.source_remove(state["failsafe_id"])
            state["failsafe_id"] = 0
        fd = state["lock_fd"]
        if fd is not None:
            state["lock_fd"] = None
            try:
                os.close(fd)
            except OSError:
                pass
            log_msg(f"Gio delay inhibitor released ({reason})")

    def acquire_lock():
        if state["lock_fd"] is not None:
            return
        try:
            res, fd_list = bus.call_with_unix_fd_list_sync(
                "org.freedesktop.login1",
                "/org/freedesktop/login1",
                "org.freedesktop.login1.Manager",
                "Inhibit",
                GLib.Variant("(ssss)", ("sleep", "Quickshell", "Smooth OLED sleep transition", "delay")),
                GLib.VariantType("(h)"),
                Gio.DBusCallFlags.NONE,
                2000,
                None,
                None,
            )
            if res and fd_list:
                idx = res.unpack()[0]
                fd_val = fd_list.get(idx)
                state["lock_fd"] = os.dup(fd_val)
                log_msg(f"Delay inhibitor acquired via Gio (fd={state['lock_fd']})")
        except Exception as e:
            log_msg(f"Gio Inhibit failed: {e}")

    def on_signal(connection, sender, path, iface, sig_name, params, *args):
        sleeping = bool(params.unpack()[0])
        if sleeping:
            if state["lock_fd"] is not None and not state["failsafe_id"]:
                state["failsafe_id"] = GLib.timeout_add(3500, lambda: (release_lock("failsafe timeout"), False)[1])
            log_msg("Signal PrepareForSleep(true) via Gio")
            emit("PREPARE_SLEEP")
        else:
            if state["failsafe_id"]:
                GLib.source_remove(state["failsafe_id"])
                state["failsafe_id"] = 0
            log_msg("Signal PrepareForSleep(false) via Gio")
            acquire_lock()
            emit("WAKE_SLEEP")

    bus.signal_subscribe(
        "org.freedesktop.login1",
        "org.freedesktop.login1.Manager",
        "PrepareForSleep",
        "/org/freedesktop/login1",
        None,
        Gio.DBusSignalFlags.NONE,
        on_signal,
    )

    def on_stdin(source, condition):
        if condition & (GLib.IO_HUP | GLib.IO_ERR):
            loop.quit()
            return False
        data = os.read(sys.stdin.fileno(), 4096)
        if not data:
            loop.quit()
            return False
        for line in data.decode("utf-8", errors="ignore").splitlines():
            cmd = line.strip().upper()
            if cmd == "RELEASE":
                release_lock("qml RELEASE")
            elif cmd == "REACQUIRE":
                acquire_lock()
        return True

    GLib.io_add_watch(sys.stdin.fileno(), GLib.IO_IN | GLib.IO_HUP | GLib.IO_ERR, on_stdin)
    acquire_lock()
    emit("INHIBITOR_READY")
    try:
        loop.run()
    finally:
        release_lock("shutdown")


def run_monitor_fallback():
    log_msg("Falling back to monitor-only backend (no delay lock)")
    proc = subprocess.Popen(
        [
            "sh", "-c",
            "if command -v dbus-monitor >/dev/null 2>&1; then "
            "exec stdbuf -oL dbus-monitor --system \"type='signal',interface='org.freedesktop.login1.Manager',member='PrepareForSleep'\"; "
            "elif command -v gdbus >/dev/null 2>&1; then "
            "exec stdbuf -oL gdbus monitor --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1; "
            "fi"
        ],
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        text=True,
        bufsize=1,
    )
    emit("INHIBITOR_READY")
    awaiting_bool = False
    try:
        for line in proc.stdout:
            if "PrepareForSleep" in line and "true" in line:
                awaiting_bool = False
                emit("PREPARE_SLEEP")
            elif "PrepareForSleep" in line and "false" in line:
                awaiting_bool = False
                emit("WAKE_SLEEP")
            elif "member=PrepareForSleep" in line:
                awaiting_bool = True
            elif awaiting_bool and "boolean " in line:
                awaiting_bool = False
                emit("PREPARE_SLEEP" if "true" in line else "WAKE_SLEEP")
    finally:
        proc.terminate()


def main():
    try:
        run_sdbus_backend()
        return
    except Exception as e:
        log_msg(f"sd-bus backend unavailable: {e}")

    try:
        run_gio_backend()
        return
    except Exception as e:
        log_msg(f"Gio backend unavailable: {e}")

    run_monitor_fallback()


if __name__ == "__main__":
    main()
