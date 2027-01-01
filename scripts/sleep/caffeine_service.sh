#!/usr/bin/env bash
set -euo pipefail

ACTION="${1:-}"
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/tmp}"
FLAG="${RUNTIME_DIR}/quickshell-caffeine-active"
PID_FILE="${RUNTIME_DIR}/quickshell-caffeine.pid"
UNIT="quickshell-caffeine.service"

has_systemd_user() {
    command -v systemctl >/dev/null 2>&1 && systemctl --user show-environment >/dev/null 2>&1
}

start_caffeine() {
    touch "$FLAG"

    if has_systemd_user; then
        if systemctl --user is-active --quiet "$UNIT"; then
            exit 0
        fi
        systemctl --user reset-failed "$UNIT" 2>/dev/null || true
        if systemctl --user cat "$UNIT" >/dev/null 2>&1; then
            systemctl --user start "$UNIT"
        else
            systemd-run --user \
                --unit=quickshell-caffeine \
                --description="Quickshell Caffeine (keep awake & ignore lid switch)" \
                --property=PartOf=graphical-session.target \
                --collect \
                -- /usr/bin/systemd-inhibit \
                    --what=handle-lid-switch:sleep:idle \
                    --who="Quickshell Caffeine" \
                    --why="Keep awake mode active" \
                    --mode=block \
                    /usr/bin/sleep infinity
        fi
        exit 0
    fi

    # Non-systemd fallback
    if [ -f "$PID_FILE" ]; then
        old_pid="$(cat "$PID_FILE" 2>/dev/null || true)"
        if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
            exit 0
        fi
    fi
    setsid /usr/bin/systemd-inhibit \
        --what=handle-lid-switch:sleep:idle \
        --who="Quickshell Caffeine" \
        --why="Keep awake mode active" \
        --mode=block \
        /usr/bin/sleep infinity </dev/null >/dev/null 2>&1 &
    printf '%s\n' "$!" > "$PID_FILE"
}

stop_caffeine() {
    rm -f "$FLAG"

    if has_systemd_user; then
        systemctl --user stop "$UNIT" 2>/dev/null || true
    fi

    if [ -f "$PID_FILE" ]; then
        old_pid="$(cat "$PID_FILE" 2>/dev/null || true)"
        if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
            kill "$old_pid" 2>/dev/null || true
        fi
        rm -f "$PID_FILE"
    fi
}

case "$ACTION" in
    start) start_caffeine ;;
    stop)  stop_caffeine ;;
    *)
        echo "Usage: $0 {start|stop}" >&2
        exit 2
        ;;
esac
