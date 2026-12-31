#!/usr/bin/env bash
# FeatherQs post-install dependency helper (idempotent)
# Installs missing Python modules (RapidOCR, ONNX Runtime, optional OpenVINO)
# into the Quickshell venv, checks/installs missing Arch/CachyOS packages,
# and creates required cache/config directories.

set -euo pipefail

INSTALL_OPENVINO=true
SKIP_SYSTEM=false

for arg in "$@"; do
    case "$arg" in
        --no-openvino)
            INSTALL_OPENVINO=false
            ;;
        --skip-system)
            SKIP_SYSTEM=true
            ;;
        -h|--help)
            cat <<'EOF'
Usage: ./install.sh [OPTIONS]

Installs missing FeatherQs dependencies for an already-cloned config.

Options:
  --no-openvino   Skip optional OpenVINO accelerator (use ONNX Runtime only)
  --skip-system   Skip pacman/AUR package checks (Python venv & dirs only)
  -h, --help      Show this help message
EOF
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            echo "Run './install.sh --help' for usage." >&2
            exit 1
            ;;
    esac
done

info() { printf '\033[1;34m[FeatherQs]\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m[OK]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*" >&2; }
err()  { printf '\033[1;31m[ERROR]\033[0m %s\n' "$*" >&2; }

install_py_packages() {
    local py="$1"
    shift
    if command -v uv >/dev/null 2>&1; then
        uv pip install --python "$py" "$@"
    else
        if ! "$py" -m pip --version >/dev/null 2>&1; then
            "$py" -m ensurepip --upgrade
        fi
        "$py" -m pip install "$@"
    fi
}

# 1. Locate or create Python venv
info "[1/4] Checking Python virtual environment..."
RAW_VENV="${ILLOGICAL_IMPULSE_VIRTUAL_ENV:-$HOME/.local/state/quickshell/.venv}"
VENV_DIR="${RAW_VENV/#\~/$HOME}"
PYTHON_BIN="$VENV_DIR/bin/python"

if [[ ! -x "$PYTHON_BIN" ]]; then
    info "Creating venv at $VENV_DIR..."
    mkdir -p "$(dirname "$VENV_DIR")"
    if command -v uv >/dev/null 2>&1; then
        uv venv --system-site-packages "$VENV_DIR"
    elif command -v python3 >/dev/null 2>&1; then
        python3 -m venv --system-site-packages "$VENV_DIR"
    else
        err "python3 not found. Please install python first."
        exit 1
    fi
fi
ok "Using Python: $PYTHON_BIN"

# 2. Check and install missing Python modules into the venv
info "[2/4] Checking Python modules (OCR & Screen Translator)..."
py_checks=(
    "rapidocr:rapidocr"
    "onnxruntime:onnxruntime"
    "cv2:opencv-python-headless"
    "numpy:numpy"
    "PIL:pillow"
)
missing_py=()
for entry in "${py_checks[@]}"; do
    mod="${entry%%:*}"
    pkg="${entry##*:}"
    if ! "$PYTHON_BIN" -c "import ${mod}" >/dev/null 2>&1; then
        missing_py+=("$pkg")
    fi
done

if (( ${#missing_py[@]} > 0 )); then
    info "Installing missing Python packages: ${missing_py[*]}"
    install_py_packages "$PYTHON_BIN" "${missing_py[@]}"
    ok "Installed: ${missing_py[*]}"
else
    ok "All required Python modules are already installed."
fi

if $INSTALL_OPENVINO && [[ "$(uname -m)" == "x86_64" ]]; then
    if "$PYTHON_BIN" -c "import openvino" >/dev/null 2>&1; then
        ok "Optional OpenVINO accelerator is already installed."
    else
        info "Installing optional OpenVINO accelerator for faster OCR/Screen Translator..."
        if install_py_packages "$PYTHON_BIN" openvino; then
            ok "OpenVINO installed."
        else
            warn "OpenVINO installation failed — OCR/Screen Translator will automatically fall back to ONNX Runtime."
        fi
    fi
elif ! $INSTALL_OPENVINO; then
    info "Skipping OpenVINO (--no-openvino)."
else
    info "Skipping OpenVINO on architecture $(uname -m)."
fi

# 3. Check and install missing system packages
if $SKIP_SYSTEM; then
    info "[3/4] Skipping system package checks (--skip-system)."
else
    info "[3/4] Checking system packages..."
    sys_checks=(
        "jq:jq"
        "curl:curl"
        "unzip:unzip"
        "zip:zip"
        "magick:imagemagick"
        "ffmpeg:ffmpeg"
        "socat:socat"
        "grim:grim"
        "slurp:slurp"
        "wl-copy:wl-clipboard"
        "notify-send:libnotify"
        "playerctl:playerctl"
    )
    missing_cmds=()
    missing_pacman=()
    for entry in "${sys_checks[@]}"; do
        cmd="${entry%%:*}"
        pkg="${entry##*:}"
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing_cmds+=("$cmd")
            missing_pacman+=("$pkg")
        fi
    done

    if ! command -v kdialog >/dev/null 2>&1 \
        && ! command -v zenity >/dev/null 2>&1 \
        && ! command -v yad >/dev/null 2>&1; then
        missing_cmds+=("kdialog/zenity/yad")
        missing_pacman+=("zenity")
    fi

    if command -v pacman >/dev/null 2>&1; then
        if (( ${#missing_pacman[@]} > 0 )); then
            info "Installing missing packages via pacman: ${missing_pacman[*]}"
            sudo pacman -S --needed "${missing_pacman[@]}"
            ok "Installed: ${missing_pacman[*]}"
        else
            ok "All required system packages are already installed."
        fi

        if ! command -v mpvpaper >/dev/null 2>&1; then
            if command -v yay >/dev/null 2>&1; then
                info "Installing optional mpvpaper (for live wallpapers) via yay..."
                yay -S --needed mpvpaper || warn "Failed to install mpvpaper — live wallpapers will be unavailable."
            elif command -v paru >/dev/null 2>&1; then
                info "Installing optional mpvpaper (for live wallpapers) via paru..."
                paru -S --needed mpvpaper || warn "Failed to install mpvpaper — live wallpapers will be unavailable."
            else
                warn "mpvpaper not found (optional, needed for live wallpapers). Install it from AUR (yay -S mpvpaper or paru -S mpvpaper)."
            fi
        else
            ok "Optional mpvpaper is already installed."
        fi
    else
        if (( ${#missing_cmds[@]} > 0 )); then
            warn "Non-Arch system detected. Please install missing tools manually: ${missing_cmds[*]}"
        else
            ok "All required CLI tools are already installed."
        fi
        if ! command -v mpvpaper >/dev/null 2>&1; then
            warn "mpvpaper not found (optional, needed for live wallpapers)."
        fi
    fi
fi

# 4. Ensure FeatherQs directories exist
info "[4/4] Ensuring required directories exist..."
mkdir -p \
    "$HOME/.config/illogical-impulse/presets" \
    "$HOME/.cache/quickshell/presets" \
    "$HOME/.cache/quickshell/presets_imported" \
    "$HOME/.cache/quickshell/openvino-cache"
ok "Directories are ready."

echo ""
ok "FeatherQs dependency setup complete!"
info "Restart Quickshell to apply changes:"
echo "  killall qs 2>/dev/null; qs -c FeatherQs >/dev/null 2>&1 & disown"
