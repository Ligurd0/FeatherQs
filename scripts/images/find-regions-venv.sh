#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
VENV_DIR="${ILLOGICAL_IMPULSE_VIRTUAL_ENV/#\~/$HOME}"
PYTHON_BIN="${VENV_DIR:+$VENV_DIR/bin/python}"

if [[ ! -x "$PYTHON_BIN" ]]; then
    PYTHON_BIN="$HOME/.local/state/quickshell/.venv/bin/python"
fi
if [[ ! -x "$PYTHON_BIN" ]]; then
    PYTHON_BIN="python3"
fi

exec "$PYTHON_BIN" -E "$SCRIPT_DIR/find_regions.py" "$@"
