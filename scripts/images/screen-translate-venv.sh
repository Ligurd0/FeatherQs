#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

use_stdlib=false
for arg in "$@"; do
    if [[ "$arg" == "--from-ocr-cache" ]]; then
        use_stdlib=true
        break
    fi
done

if [[ "$use_stdlib" == true ]]; then
    PYTHON_BIN="$(command -v python3 || true)"
    if [[ -z "$PYTHON_BIN" ]]; then
        VENV_DIR="${ILLOGICAL_IMPULSE_VIRTUAL_ENV/#\~/$HOME}"
        PYTHON_BIN="${VENV_DIR:+$VENV_DIR/bin/python}"
    fi
    if [[ ! -x "$PYTHON_BIN" ]]; then
        PYTHON_BIN="$HOME/.local/state/quickshell/.venv/bin/python"
    fi
    exec "$PYTHON_BIN" -E -S "$SCRIPT_DIR/screen_translate.py" "$@"
fi

VENV_DIR="${ILLOGICAL_IMPULSE_VIRTUAL_ENV/#\~/$HOME}"
PYTHON_BIN="${VENV_DIR:+$VENV_DIR/bin/python}"
if [[ ! -x "$PYTHON_BIN" ]]; then
    PYTHON_BIN="$HOME/.local/state/quickshell/.venv/bin/python"
fi
if [[ ! -x "$PYTHON_BIN" ]]; then
    PYTHON_BIN="python3"
fi

exec "$PYTHON_BIN" -E "$SCRIPT_DIR/screen_translate.py" "$@"
