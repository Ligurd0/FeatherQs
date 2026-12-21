#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

wayland-scanner client-header input-method-unstable-v2.xml input-method-unstable-v2-client-protocol.h
wayland-scanner private-code input-method-unstable-v2.xml input-method-unstable-v2-client-protocol.c

gcc -O2 -Wall -Wextra \
    -o touch_osk_watcher \
    touch_osk_watcher.c \
    input-method-unstable-v2-client-protocol.c \
    -lwayland-client -lm

chmod +x touch_osk_watcher
echo "Built $SCRIPT_DIR/touch_osk_watcher"
