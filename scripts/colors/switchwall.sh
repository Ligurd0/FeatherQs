#!/usr/bin/env bash

QUICKSHELL_CONFIG_NAME="ii"
XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
CONFIG_DIR="$XDG_CONFIG_HOME/quickshell/$QUICKSHELL_CONFIG_NAME"
CACHE_DIR="$XDG_CACHE_HOME/quickshell"
STATE_DIR="$XDG_STATE_HOME/quickshell"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHELL_CONFIG_FILE="$XDG_CONFIG_HOME/illogical-impulse/config.json"
MATUGEN_DIR="$XDG_CONFIG_HOME/matugen"
terminalscheme="$SCRIPT_DIR/terminal/scheme-base.json"
WALLPAPER_CACHE_SCRIPT="$SCRIPT_DIR/../lib/wallpaper-cache.py"

# shellcheck source=../lib/config.sh
source "$SCRIPT_DIR/../lib/config.sh"

# Loaded once per invocation to avoid ~12 redundant jq forks
CFG_AI_STYLING="false"
CFG_FORCE_DARK="false"
CFG_ENABLE_APPS_SHELL="true"
CFG_ENABLE_QT_APPS="true"
CFG_LOCK_KONSOLE="true"
CFG_HARMONY=""
CFG_HARMONIZE_THRESHOLD=""
CFG_TERM_FG_BOOST=""
CFG_PALETTE_TYPE="auto"
CFG_NAMED_SCHEME=""
CFG_NAMED_PRIMARY=""
CFG_NAMED_SECONDARY=""
CFG_ACCENT_COLOR=""
CFG_WALLPAPER_PATH=""
CFG_CACHE_BLUR_COLORS="true"
CFG_PROMPT_UPSCALE="true"
CFG_COLLAGE_ENABLE="false"

load_shell_config() {
    [ -f "$SHELL_CONFIG_FILE" ] || return 0
    local out
    out="$(jq -r '
        def s(v): if v == null then "" else (v | tostring) end;
        def b(v; d): if v == null then d else v end;
        [
            s(b(.background.widgets.clock.cookie.aiStyling; false)),
            s(b(.appearance.wallpaperTheming.terminalGenerationProps.forceDarkMode; false)),
            s(b(.appearance.wallpaperTheming.enableAppsAndShell; true)),
            s(b(.appearance.wallpaperTheming.enableQtApps; true)),
            s(b(.appearance.wallpaperTheming.lockKonsoleColors; true)),
            s(.appearance.wallpaperTheming.terminalGenerationProps.harmony),
            s(.appearance.wallpaperTheming.terminalGenerationProps.harmonizeThreshold),
            s(.appearance.wallpaperTheming.terminalGenerationProps.termFgBoost),
            s(.appearance.palette.type // "auto"),
            s(.appearance.palette.namedScheme // ""),
            s(.appearance.palette.namedSchemePrimary // ""),
            s(.appearance.palette.namedSchemeSecondary // ""),
            s(.appearance.palette.accentColor // ""),
            s(.background.wallpaperPath // ""),
            s(b(.background.cacheBlurAndColors; true)),
            s(b(.background.promptUpscale; true)),
            s(b(.background.collage.enable; false))
        ] | join("\u001f")
    ' "$SHELL_CONFIG_FILE" 2>/dev/null || true)"
    [ -n "$out" ] || return 0
    IFS=$'\x1f' read -r \
        CFG_AI_STYLING CFG_FORCE_DARK CFG_ENABLE_APPS_SHELL CFG_ENABLE_QT_APPS \
        CFG_LOCK_KONSOLE CFG_HARMONY CFG_HARMONIZE_THRESHOLD CFG_TERM_FG_BOOST \
        CFG_PALETTE_TYPE CFG_NAMED_SCHEME CFG_NAMED_PRIMARY CFG_NAMED_SECONDARY \
        CFG_ACCENT_COLOR CFG_WALLPAPER_PATH CFG_CACHE_BLUR_COLORS CFG_PROMPT_UPSCALE \
        CFG_COLLAGE_ENABLE <<< "$out"
}

handle_kde_material_you_colors() {
    if [[ "$CFG_ENABLE_QT_APPS" == "false" ]]; then
        return
    fi

    local kde_scheme_variant=""
    case "$type_flag" in
        scheme-content|scheme-expressive|scheme-fidelity|scheme-fruit-salad|scheme-monochrome|scheme-neutral|scheme-rainbow|scheme-tonal-spot)
            kde_scheme_variant="$type_flag"
            ;;
        *)
            kde_scheme_variant="scheme-tonal-spot"
            ;;
    esac

    # Konsole lock: the kde-material-you-colors wrapper also rewrites the
    # Konsole profiles' [Appearance] ColorScheme/Font to the generated
    # MaterialYou values. Snapshot the profiles first and restore them after
    # the wrapper runs so Konsole keeps the user's own color scheme while
    # every other app is still themed.
    KONSOLE_DIR="$HOME/.local/share/konsole"
    konsole_backup_dir="$STATE_DIR/user/generated/konsole-lock-backup"
    lock_konsole="${CFG_LOCK_KONSOLE:-true}"

    konsole_lock_backup() {
        [ ! -d "$konsole_backup_dir" ] && mkdir -p "$konsole_backup_dir"
        find "$KONSOLE_DIR" -maxdepth 1 -name "*.profile" -type f -exec cp -f {} "$konsole_backup_dir/" \;
    }

    konsole_lock_restore() {
        if [ -d "$konsole_backup_dir" ] && compgen -G "$konsole_backup_dir/*.profile" > /dev/null; then
            for f in "$konsole_backup_dir"/*.profile; do
                cp -f "$f" "$KONSOLE_DIR/$(basename "$f")" 2>/dev/null || true
            done
        fi
    }

    if [[ "$lock_konsole" == "true" && -d "$KONSOLE_DIR" ]]; then
        konsole_lock_backup
    fi

    "$XDG_CONFIG_HOME"/matugen/templates/kde/kde-material-you-colors-wrapper.sh --scheme-variant "$kde_scheme_variant"

    if [[ "$lock_konsole" == "true" ]]; then
        konsole_lock_restore
    fi

    # kde-material-you-colors rewrites the KDE icon theme from its own config.
    # Re-assert the managed theme after the wrapper, but only when the user
    # enabled the override (the manager enforces that policy).
    apply_icon_override_safety_net "$mode_flag"
}

pre_process() {
    local mode_flag="$1"
    local current_scheme
    current_scheme="$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null | tr -d "'" || true)"
    if [[ "$mode_flag" == "dark" && "$current_scheme" != "prefer-dark" ]]; then
        gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
        gsettings set org.gnome.desktop.interface gtk-theme 'adw-gtk3-dark'
    elif [[ "$mode_flag" == "light" && "$current_scheme" != "prefer-light" ]]; then
        gsettings set org.gnome.desktop.interface color-scheme 'prefer-light'
        gsettings set org.gnome.desktop.interface gtk-theme 'adw-gtk3'
    fi

    if [ ! -d "$CACHE_DIR"/user/generated ]; then
        mkdir -p "$CACHE_DIR"/user/generated
    fi
}

update_icon_scheme() {
    local mode_flag="$1"
    local manager="$SCRIPT_DIR/../theming/icon-theme-manager.sh"
    [ -x "$manager" ] || return 0
    bash "$manager" --sync --apply --mode "$mode_flag" --source wallpaper || true
}

apply_icon_override_safety_net() {
    local mode_flag="$1"
    local manager="$SCRIPT_DIR/../theming/icon-theme-manager.sh"
    [ -x "$manager" ] || return 0
    bash "$manager" --post-kde --mode "$mode_flag" || true
}

post_process() {
    local screen_width="$1"
    local screen_height="$2"
    local wallpaper_path="$3"
    local colors_lock_flag="$4"

    if [[ -n "$colors_lock_flag" ]]; then
        return
    fi

    handle_kde_material_you_colors </dev/null >/dev/null 2>&1 &
    "$SCRIPT_DIR/code/material-code-set-color.sh" </dev/null >/dev/null 2>&1 &
}

apply_named_scheme() {
    local mode_flag="$1"
    local wallpaper_path="$2"
    python3 "$SCRIPT_DIR/named_scheme.py" \
        --scheme "$named_scheme" \
        --mode "$mode_flag" \
        --image "$wallpaper_path" \
        --primary "$named_primary" \
        --secondary "$named_secondary" \
        --scss "$STATE_DIR/user/generated/material_colors.scss" \
        --cache "$STATE_DIR/user/generated/color.txt" || {
            notify-send "Color scheme" "'$named_scheme' is invalid, going back to Material colors" -a "Shell"
            config_json_update "$SHELL_CONFIG_FILE" '.appearance.palette.namedScheme = ""'
            return 1
        }
    "$SCRIPT_DIR"/applycolor.sh
    update_icon_scheme "$mode_flag"
    apply_named_qt </dev/null >/dev/null 2>&1 &
    "$SCRIPT_DIR/code/material-code-set-color.sh" </dev/null >/dev/null 2>&1 &
}

apply_named_qt() {
    if [[ "$CFG_ENABLE_QT_APPS" == "false" ]]; then
        return
    fi
    command -v plasma-apply-colorscheme >/dev/null || return
    plasma-apply-colorscheme IllogicalNamed2 >/dev/null 2>&1
    plasma-apply-colorscheme IllogicalNamed >/dev/null 2>&1
}

check_and_prompt_upscale() {
    [[ "$CFG_PROMPT_UPSCALE" == "false" ]] && return
    local img="$1"
    if [[ "$CFG_COLLAGE_ENABLE" == "true" ]]; then
        return
    fi
    local min_width_desired="" min_height_desired=""
    read -r min_width_desired min_height_desired < <(hyprctl monitors -j 2>/dev/null | jq -r '[([.[].width] | max), ([.[].height] | max)] | @tsv' 2>/dev/null || true)

    if command -v identify &>/dev/null && [ -f "$img" ] && [[ -n "$min_width_desired" && -n "$min_height_desired" ]]; then
        local img_width="" img_height=""
        if is_video "$img"; then
            img_width=$min_width_desired
            img_height=$min_height_desired
        else
            read -r img_width img_height < <(identify -format "%w %h\n" "$img" 2>/dev/null | head -n 1 || true)
        fi
        if [[ -n "$img_width" && -n "$img_height" ]] && [[ "$img_width" -lt "$min_width_desired" || "$img_height" -lt "$min_height_desired" ]]; then
            action=$(notify-send -t 8000 "Upscale?" \
                "Image resolution (${img_width}x${img_height}) is lower than screen resolution (${min_width_desired}x${min_height_desired})" \
                -A "open_upscayl=Open Upscayl"\
                -a "Wallpaper switcher")
            if [[ "$action" == "open_upscayl" ]]; then
                if command -v upscayl &>/dev/null; then
                    nohup upscayl > /dev/null 2>&1 &
                else
                    action2=$(notify-send \
                        -a "Wallpaper switcher" \
                        -c "im.error" \
                        -A "install_upscayl=Install Upscayl (Arch)" \
                        "Install Upscayl?" \
                        "yay -S upscayl-bin")
                    if [[ "$action2" == "install_upscayl" ]]; then
                        if command -v yay &>/dev/null; then
                            kitty -1 yay -S upscayl-bin
                        elif command -v paru &>/dev/null; then
                            kitty -1 paru -S upscayl-bin
                        else
                            kitty -1 sudo pacman -S upscayl-bin
                        fi
                        if command -v upscayl &>/dev/null; then
                            nohup upscayl > /dev/null 2>&1 &
                        fi
                    fi
                fi
            fi
        fi
    fi
}

LIVEWALLPAPER_SCRIPT="$SCRIPT_DIR/livewallpaper.sh"
CUSTOM_DIR="$XDG_CONFIG_HOME/hypr/custom"
RESTORE_SCRIPT_DIR="$CUSTOM_DIR/scripts"
RESTORE_SCRIPT="$RESTORE_SCRIPT_DIR/__restore_video_wallpaper.sh"
THUMBNAIL_DIR="$RESTORE_SCRIPT_DIR/mpvpaper_thumbnails"

is_video() {
    local extension="${1##*.}"
    extension="${extension,,}"
    case "$extension" in
        mp4|webm|mkv|avi|mov|gif|m4v|ogv) return 0 ;;
        *) return 1 ;;
    esac
}

kill_existing_mpvpaper() {
    if [[ -x "$LIVEWALLPAPER_SCRIPT" ]]; then
        "$LIVEWALLPAPER_SCRIPT" stop
    else
        pkill -x mpvpaper 2>/dev/null || true
    fi
}

extract_video_thumbnail() {
    local video_path="$1"
    if [[ -f "$WALLPAPER_CACHE_SCRIPT" ]] && command -v python3 &>/dev/null; then
        python3 "$WALLPAPER_CACHE_SCRIPT" frame0 "$video_path" 2>/dev/null && return 0
    fi
    mkdir -p "$THUMBNAIL_DIR"
    local hash
    hash="$(printf '%s' "$video_path" | md5sum | cut -d' ' -f1)"
    # Use frame 0 so the thumbnail matches mpvpaper's exact starting frame pixel-for-pixel.
    local thumbnail="$THUMBNAIL_DIR/${hash}_f0.jpg"

    if [[ -f "$thumbnail" && "$thumbnail" -nt "$video_path" && -s "$thumbnail" ]]; then
        printf '%s\n' "$thumbnail"
        return 0
    fi

    local tmp="$thumbnail.$$.tmp.jpg"
    rm -f "$tmp"

    ffmpeg -y -nostdin -loglevel error -i "$video_path" -frames:v 1 -q:v 2 "$tmp" 2>/dev/null || true

    if [[ -s "$tmp" ]]; then
        mv -f "$tmp" "$thumbnail"
        printf '%s\n' "$thumbnail"
        return 0
    fi

    rm -f "$tmp"
    return 1
}

create_restore_script() {
    local video_path="$1"
    mkdir -p "$RESTORE_SCRIPT_DIR"
    local quoted_helper quoted_video
    quoted_helper="$(printf '%q' "$LIVEWALLPAPER_SCRIPT")"
    quoted_video="$(printf '%q' "$video_path")"
    cat > "$RESTORE_SCRIPT.tmp" << EOF
#!/bin/bash
# Generated by switchwall.sh - Don't modify it by yourself.
# Time: $(date)

exec $quoted_helper start $quoted_video
EOF
    mv "$RESTORE_SCRIPT.tmp" "$RESTORE_SCRIPT"
    chmod +x "$RESTORE_SCRIPT"
}

remove_restore() {
    mkdir -p "$RESTORE_SCRIPT_DIR"
    cat > "$RESTORE_SCRIPT.tmp" << EOF
#!/bin/bash
# The content of this script will be generated by switchwall.sh - Don't modify it by yourself.
EOF
    mv "$RESTORE_SCRIPT.tmp" "$RESTORE_SCRIPT"
}

set_wallpaper_and_thumbnail() {
    local path="$1"
    local thumb="$2"
    if [ -f "$SHELL_CONFIG_FILE" ]; then
        config_json_update "$SHELL_CONFIG_FILE" --arg path "$path" --arg thumb "$thumb" \
            '.background.wallpaperPath = $path | .background.thumbnailPath = $thumb'
    fi
}

set_wallpaper_path() {
    local path="$1"
    if [ -f "$SHELL_CONFIG_FILE" ]; then
        config_json_update "$SHELL_CONFIG_FILE" --arg path "$path" '.background.wallpaperPath = $path'
    fi
}

set_thumbnail_path() {
    local path="$1"
    if [ -f "$SHELL_CONFIG_FILE" ]; then
        config_json_update "$SHELL_CONFIG_FILE" --arg path "$path" '.background.thumbnailPath = $path'
    fi
}

categorize_wallpaper() {
    img_cat=$("$SCRIPT_DIR/../ai/gemini-categorize-wallpaper.sh" "$1")
    echo "$img_cat" > "$STATE_DIR/user/generated/wallpaper/category.txt"
}

run_deferred_post_theme() {
    local mode_flag="$1"
    local imgpath="$2"
    local colors_lock_flag="$3"
    local tok_file="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/fqs-live-posttheme.token"
    local tok="$$-$RANDOM"
    printf '%s\n' "$tok" > "$tok_file"
    (
        sleep 1.35
        [[ "$(cat "$tok_file" 2>/dev/null || true)" == "$tok" ]] || exit 0
        nice -n 15 "$SCRIPT_DIR"/applycolor.sh
        nice -n 15 update_icon_scheme "$mode_flag"
        post_process "" "" "$imgpath" "$colors_lock_flag"
    ) </dev/null >/dev/null 2>&1 &
}

switch() {
    imgpath="$1"
    mode_flag="$2"
    type_flag="$3"
    color_flag="$4"
    color="$5"
    colors_only_flag="$6"
    colors_lock_flag="$7"
    local requested_type="${8:-$type_flag}"
    local mpv_start_pid=""
    local theme_source=""

    if [[ "$CFG_AI_STYLING" == "true" && -z "$colors_only_flag" ]]; then
        categorize_wallpaper "$imgpath" </dev/null >/dev/null 2>&1 &
    fi

    matugen_args=(--source-color-index 0)

    if [[ "$color_flag" == "1" ]]; then
        matugen_args+=(color hex "$color")
        generate_colors_material_args=(--color "$color")
    else
        if [[ -z "$imgpath" ]]; then
            echo 'Aborted'
            exit 0
        fi

        if [[ -z "$colors_only_flag" && -z "$skip_mpv_flag" ]]; then
            kill_existing_mpvpaper
        fi

        if is_video "$imgpath"; then
            missing_deps=()
            if ! command -v mpvpaper &> /dev/null; then
                missing_deps+=("mpvpaper")
            fi
            if ! command -v ffmpeg &> /dev/null; then
                missing_deps+=("ffmpeg")
            fi
            if [ ${#missing_deps[@]} -gt 0 ]; then
                echo "Missing deps: ${missing_deps[*]}"
                echo "Arch: sudo pacman -S ${missing_deps[*]}"
                action=$(notify-send \
                    -a "Wallpaper switcher" \
                    -c "im.error" \
                    -A "install_arch=Install (Arch)" \
                    "Can't switch to video wallpaper" \
                    "Missing dependencies: ${missing_deps[*]}")
                if [[ "$action" == "install_arch" ]]; then
                    kitty -1 sudo pacman -S "${missing_deps[*]}"
                    if command -v mpvpaper &>/dev/null && command -v ffmpeg &>/dev/null; then
                        notify-send 'Wallpaper switcher' 'Alright, try again!' -a "Wallpaper switcher"
                    fi
                fi
                exit 0
            fi

            if [[ -n "$pre_video_thumb" && -f "$pre_video_thumb" ]]; then
                thumbnail="$pre_video_thumb"
            else
                thumbnail="$(extract_video_thumbnail "$imgpath" || true)"
            fi

            if [[ -n "$thumbnail" && -f "$thumbnail" ]]; then
                if [[ -z "$colors_only_flag" ]]; then
                    create_restore_script "$imgpath"
                    # Trigger Background.qml's shader transition immediately while mpvpaper boots in parallel
                    set_wallpaper_and_thumbnail "$imgpath" "$thumbnail"
                    if [[ -z "$skip_mpv_flag" ]]; then
                        local start_args=("start" "$imgpath")
                        if [[ -n "$monitors_flag" ]]; then
                            start_args+=("--monitors" "$monitors_flag")
                        fi
                        if [[ -n "$start_paused_flag" ]]; then
                            start_args+=("--force" "--paused")
                        fi
                        "$LIVEWALLPAPER_SCRIPT" "${start_args[@]}" >/dev/null &
                        mpv_start_pid=$!
                    fi
                fi
                theme_source="$thumbnail"
                matugen_args+=(image "$thumbnail")
                generate_colors_material_args=(--path "$thumbnail")
            else
                echo "Cannot create image to colorgen"
                if [[ -z "$colors_only_flag" ]]; then
                    remove_restore
                fi
                exit 1
            fi
        else
            if [[ "$CFG_PROMPT_UPSCALE" != "false" && -z "$colors_only_flag" ]]; then
                check_and_prompt_upscale "$imgpath" </dev/null >/dev/null 2>&1 &
            fi
            theme_source="$imgpath"
            matugen_args+=(image "$imgpath")
            generate_colors_material_args=(--path "$imgpath")
            if [[ -z "$colors_only_flag" ]]; then
                set_wallpaper_path "$imgpath"
                remove_restore
            fi
        fi
    fi

    if [[ -z "$mode_flag" ]]; then
        current_mode=$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null | tr -d "'")
        if [[ "$current_mode" == "prefer-dark" ]]; then
            mode_flag="dark"
        else
            mode_flag="light"
        fi
    fi

    local force_dark_num=0
    if [[ "$CFG_FORCE_DARK" == "true" ]]; then
        force_dark_num=1
    fi

    if [[ -n "$mode_flag" ]]; then
        matugen_args+=(--mode "$mode_flag")
        if [[ "$force_dark_num" -eq 1 ]]; then
            generate_colors_material_args+=(--mode "dark")
        else
            generate_colors_material_args+=(--mode "$mode_flag")
        fi
    fi

    if [[ -n "$named_scheme" && -z "$noswitch_flag" && -z "$colors_lock_flag" ]]; then
        [[ -n "$mpv_start_pid" ]] && wait "$mpv_start_pid" || true
        return
    fi

    pre_process "$mode_flag"

    if [[ "$CFG_ENABLE_APPS_SHELL" == "false" ]]; then
        echo "App and shell theming disabled, skipping matugen and color generation"
        [[ -n "$mpv_start_pid" ]] && wait "$mpv_start_pid" || true
        return
    fi

    [[ "$CFG_HARMONY" != "null" && -n "$CFG_HARMONY" ]] && generate_colors_material_args+=(--harmony "$CFG_HARMONY")
    [[ "$CFG_HARMONIZE_THRESHOLD" != "null" && -n "$CFG_HARMONIZE_THRESHOLD" ]] && generate_colors_material_args+=(--harmonize_threshold "$CFG_HARMONIZE_THRESHOLD")
    [[ "$CFG_TERM_FG_BOOST" != "null" && -n "$CFG_TERM_FG_BOOST" ]] && generate_colors_material_args+=(--term_fg_boost "$CFG_TERM_FG_BOOST")

    colors_json_path="$STATE_DIR/user/generated/colors.json"
    if [[ -n "$named_scheme" && -z "$colors_lock_flag" ]]; then
        apply_named_scheme "$mode_flag" "$imgpath"
        [[ -n "$mpv_start_pid" ]] && wait "$mpv_start_pid" || true
        return
    fi

    # Unified theme preset cache: single theme-try-restore call skips theme-key fork, scheme_for_image, matugen & generate_colors_material on hit.
    # Key on $imgpath (never the touched frame0 cache file) so hits stay stable across LRU touches.
    local theme_key=""
    local theme_key_path="$imgpath"
    if [[ "$CFG_CACHE_BLUR_COLORS" != "false" && "$color_flag" != "1" && -z "$named_scheme" && -z "$colors_lock_flag" && -n "$theme_key_path" && -f "$theme_key_path" && -f "$WALLPAPER_CACHE_SCRIPT" ]]; then
        local restore_out
        if restore_out="$(python3 "$WALLPAPER_CACHE_SCRIPT" theme-try-restore "$theme_key_path" \
            --mode "$mode_flag" --type "$requested_type" --force-dark "$force_dark_num" \
            --harmony "$CFG_HARMONY" --threshold "$CFG_HARMONIZE_THRESHOLD" --boost "$CFG_TERM_FG_BOOST" \
            --state-dir "$STATE_DIR" --matugen-config "$MATUGEN_DIR/config.toml" 2>/dev/null)"; then
            if [[ "$restore_out" == HIT$'\t'* ]]; then
                local rest="${restore_out#HIT$'\t'}"
                theme_key="${rest%%$'\t'*}"
                rest="${rest#*$'\t'}"
                local cached_scheme="${rest%%$'\t'*}"
                local changed="${rest##*$'\t'}"
                [[ -n "$cached_scheme" ]] && type_flag="$cached_scheme"
                if [[ "$changed" == "1" ]]; then
                    if [[ -n "$skip_mpv_flag" ]] && is_video "$imgpath"; then
                        run_deferred_post_theme "$mode_flag" "$imgpath" "$colors_lock_flag"
                    elif [[ -n "$skip_mpv_flag" ]]; then
                        (
                            sleep 1.1
                            nice -n 15 "$SCRIPT_DIR"/applycolor.sh
                            nice -n 15 update_icon_scheme "$mode_flag"
                            post_process "" "" "$imgpath" "$colors_lock_flag"
                        ) </dev/null >/dev/null 2>&1 &
                    else
                        (
                            nice -n 10 "$SCRIPT_DIR"/applycolor.sh
                            nice -n 10 update_icon_scheme "$mode_flag"
                            post_process "" "" "$imgpath" "$colors_lock_flag"
                        ) </dev/null >/dev/null 2>&1 &
                    fi
                fi
                [[ -n "$mpv_start_pid" ]] && wait "$mpv_start_pid" || true
                return
            fi
        elif [[ "$restore_out" == MISS$'\t'* ]]; then
            theme_key="${restore_out#MISS$'\t'}"
        fi
    fi

    # Cache miss: resolve auto scheme now (avoids running OpenCV on cache hits)
    if [[ "$type_flag" == "auto" ]]; then
        if [[ -n "$theme_source" && -f "$theme_source" ]]; then
            detected_type="$(detect_scheme_type_from_image "$theme_source")"
            valid_detected=0
            for t in "${allowed_types[@]}"; do
                if [[ "$detected_type" == "$t" && "$detected_type" != "auto" ]]; then
                    valid_detected=1
                    break
                fi
            done
            if [[ $valid_detected -eq 1 ]]; then
                type_flag="$detected_type"
            else
                echo "[switchwall] Warning: Could not auto-detect a valid scheme, defaulting to 'scheme-tonal-spot'" >&2
                type_flag="scheme-tonal-spot"
            fi
        else
            type_flag="scheme-tonal-spot"
        fi
    fi

    [[ -n "$type_flag" ]] && matugen_args+=(--type "$type_flag") && generate_colors_material_args+=(--scheme "$type_flag")
    generate_colors_material_args+=(--termscheme "$terminalscheme" --blend_bg_fg)
    generate_colors_material_args+=(--cache "$STATE_DIR/user/generated/color.txt")

    colors_lock_json_path="$STATE_DIR/user/generated/colors-lock.json"
    colors_lock_watch_paths=(
        "$colors_json_path"
        "$XDG_CONFIG_HOME/gtk-3.0/gtk.css"
        "$XDG_CONFIG_HOME/gtk-4.0/gtk.css"
    )
    colors_lock_backups=()
    if [[ -n "$colors_lock_flag" ]]; then
        for i in "${!colors_lock_watch_paths[@]}"; do
            watch_path="${colors_lock_watch_paths[$i]}"
            if [[ -f "$watch_path" ]]; then
                backup_path="$(mktemp)"
                cp "$watch_path" "$backup_path"
                colors_lock_backups[$i]="$backup_path"
            fi
        done
    fi

    matugen "${matugen_args[@]}"

    if [[ -n "$colors_lock_flag" ]]; then
        if [[ -f "$colors_json_path" ]]; then
            cp "$colors_json_path" "$colors_lock_json_path"
        fi
        for i in "${!colors_lock_watch_paths[@]}"; do
            watch_path="${colors_lock_watch_paths[$i]}"
            backup_path="${colors_lock_backups[$i]:-}"
            if [[ -n "$backup_path" ]]; then
                mv "$backup_path" "$watch_path"
            fi
        done
    fi

    source "$(eval echo $ILLOGICAL_IMPULSE_VIRTUAL_ENV)/bin/activate"

    if [[ -n "$colors_lock_flag" ]]; then
        output_scss="$STATE_DIR/user/generated/material_colors_lock.scss"
    else
        output_scss="$STATE_DIR/user/generated/material_colors.scss"
    fi

    python3 "$SCRIPT_DIR/generate_colors_material.py" "${generate_colors_material_args[@]}" \
        > "$output_scss"
    deactivate

    if [[ "$CFG_CACHE_BLUR_COLORS" != "false" && -n "$theme_key" && -f "$WALLPAPER_CACHE_SCRIPT" ]]; then
        python3 "$WALLPAPER_CACHE_SCRIPT" theme-save "$theme_key" \
            --scheme "$type_flag" --mode "$mode_flag" \
            --state-dir "$STATE_DIR" --matugen-config "$MATUGEN_DIR/config.toml" 2>/dev/null || true
    fi

    if [[ -z "$colors_lock_flag" && -n "$skip_mpv_flag" ]]; then
        if is_video "$imgpath"; then
            run_deferred_post_theme "$mode_flag" "$imgpath" "$colors_lock_flag"
        else
            (
                sleep 1.1
                nice -n 15 "$SCRIPT_DIR"/applycolor.sh
                nice -n 15 update_icon_scheme "$mode_flag"
                post_process "" "" "$imgpath" "$colors_lock_flag"
            ) </dev/null >/dev/null 2>&1 &
        fi
    else
        if [[ -z "$colors_lock_flag" ]]; then
            "$SCRIPT_DIR"/applycolor.sh
            update_icon_scheme "$mode_flag"
        fi
        post_process "" "" "$imgpath" "$colors_lock_flag"
    fi
    [[ -n "$mpv_start_pid" ]] && wait "$mpv_start_pid" || true
}

main() {
    imgpath=""
    mode_flag=""
    type_flag=""
    color_flag=""
    color=""
    noswitch_flag=""
    colors_only_flag=""
    colors_lock_flag=""
    explicit_image=""
    start_dir_flag=""
    start_paused_flag=""
    skip_mpv_flag=""
    pre_video_thumb=""
    thumb_flag=""
    monitors_flag=""

    load_shell_config

    get_type_from_config() {
        printf '%s\n' "${CFG_PALETTE_TYPE:-auto}"
    }
    get_named_scheme_from_config() {
        printf '%s\n' "$CFG_NAMED_SCHEME"
    }
    set_named_scheme() {
        local previous
        previous="$(get_named_scheme_from_config)"
        if [[ "$previous" != "$1" ]]; then
            config_json_update "$SHELL_CONFIG_FILE" --arg name "$1" \
                '.appearance.palette.namedScheme = $name | .appearance.palette.namedSchemePrimary = "" | .appearance.palette.namedSchemeSecondary = ""'
        fi
    }
    set_named_accent() {
        local slot="$1" value="$2"
        [[ "$value" == "clear" ]] && value=""
        config_json_update "$SHELL_CONFIG_FILE" --arg slot "$slot" --arg value "$value" \
            '.appearance.palette["namedScheme" + $slot] = $value'
    }
    get_named_accent_from_config() {
        if [[ "$1" == "Primary" ]]; then
            printf '%s\n' "$CFG_NAMED_PRIMARY"
        else
            printf '%s\n' "$CFG_NAMED_SECONDARY"
        fi
    }
    get_accent_color_from_config() {
        printf '%s\n' "$CFG_ACCENT_COLOR"
    }
    set_accent_color() {
        local color="$1"
        config_json_update "$SHELL_CONFIG_FILE" --arg color "$color" '.appearance.palette.accentColor = $color'
        CFG_ACCENT_COLOR="$color"
    }

    detect_scheme_type_from_image() {
        local img="$1"
        source "$(eval echo $ILLOGICAL_IMPULSE_VIRTUAL_ENV)/bin/activate"
        "$SCRIPT_DIR"/scheme_for_image.py "$img" 2>/dev/null | tr -d '\n'
        deactivate
    }

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --mode)
                mode_flag="$2"
                shift 2
                ;;
            --type)
                type_flag="$2"
                shift 2
                ;;
            --color)
                if [[ "$2" =~ ^#?[A-Fa-f0-9]{6}$ ]]; then
                    set_accent_color "$2"
                    shift 2
                elif [[ "$2" == "clear" ]]; then
                    set_accent_color ""
                    shift 2
                else
                    set_accent_color $(hyprpicker --no-fancy)
                    shift
                fi
                ;;
            --scheme-name)
                if [[ "$2" == "clear" ]]; then
                    set_named_scheme ""
                else
                    set_named_scheme "$2"
                fi
                shift 2
                ;;
            --scheme-primary)
                set_named_accent Primary "$2"
                shift 2
                ;;
            --scheme-secondary)
                set_named_accent Secondary "$2"
                shift 2
                ;;
            --image)
                imgpath="$2"
                explicit_image="1"
                shift 2
                ;;
            --start-dir)
                start_dir_flag="$2"
                shift 2
                ;;
            --start-paused)
                start_paused_flag="1"
                shift
                ;;
            --skip-mpv)
                skip_mpv_flag="1"
                shift
                ;;
            --thumb)
                thumb_flag="$2"
                shift 2
                ;;
            --monitors)
                monitors_flag="$2"
                shift 2
                ;;
            --noswitch)
                noswitch_flag="1"
                if [[ -z "$imgpath" ]]; then
                    imgpath="$CFG_WALLPAPER_PATH"
                fi
                shift
                ;;
            --colors_lock)
                colors_lock_flag="1"
                colors_only_flag="1"
                noswitch_flag="1"
                if [[ -z "$imgpath" ]]; then
                    imgpath="$CFG_WALLPAPER_PATH"
                fi
                shift
                ;;
            *)
                if [[ -z "$imgpath" ]]; then
                    imgpath="$1"
                fi
                shift
                ;;
        esac
    done

    if [[ -n "$noswitch_flag" && -n "$explicit_image" ]]; then
        colors_only_flag="1"
    fi

    named_scheme="$(get_named_scheme_from_config)"
    if [[ -n "$named_scheme" && ! -f "$SCRIPT_DIR/schemes/$named_scheme.json" && ! -f "$(dirname "$SHELL_CONFIG_FILE")/schemes/$named_scheme.json" ]]; then
        echo "[switchwall.sh] Warning: Unknown named scheme '$named_scheme', ignoring" >&2
        named_scheme=""
    fi

    named_primary="$(get_named_accent_from_config Primary)"
    named_secondary="$(get_named_accent_from_config Secondary)"

    config_color="$(get_accent_color_from_config)"
    if [[ "$config_color" =~ ^#?[A-Fa-f0-9]{6}$ ]]; then
        color_flag="1"
        color="$config_color"
    fi

    if [[ -z "$type_flag" ]]; then
        type_flag="$(get_type_from_config)"
    fi

    allowed_types=(scheme-content scheme-expressive scheme-fidelity scheme-fruit-salad scheme-monochrome scheme-neutral scheme-rainbow scheme-tonal-spot auto)
    valid_type=0
    for t in "${allowed_types[@]}"; do
        if [[ "$type_flag" == "$t" ]]; then
            valid_type=1
            break
        fi
    done
    if [[ $valid_type -eq 0 ]]; then
        echo "[switchwall.sh] Warning: Invalid type '$type_flag', defaulting to 'auto'" >&2
        type_flag="auto"
    fi

    # Only prompt for wallpaper if not using --color and not using --noswitch and no imgpath set
    if [[ -z "$imgpath" && -z "$color_flag" && -z "$noswitch_flag" ]]; then
        if [[ -n "$start_dir_flag" && -d "$start_dir_flag" ]]; then
            cd "$start_dir_flag" || return 1
        else
            cd "$(xdg-user-dir PICTURES)/Wallpapers/showcase" 2>/dev/null || cd "$(xdg-user-dir PICTURES)/Wallpapers" 2>/dev/null || cd "$(xdg-user-dir PICTURES)" || return 1
        fi
        imgpath="$(kdialog --getopenfilename . --title 'Choose wallpaper')"
    fi

    if [[ -n "$imgpath" && -z "$noswitch_flag" ]]; then
        if [[ -n "$config_color" ]]; then
            set_accent_color ""
        fi
        color_flag=""
        color=""
    fi

    local requested_type="$type_flag"
    if [[ -n "$thumb_flag" && -f "$thumb_flag" ]]; then
        pre_video_thumb="$thumb_flag"
    elif [[ "$type_flag" == "auto" && -n "$imgpath" && -f "$imgpath" ]] && is_video "$imgpath" && command -v ffmpeg &>/dev/null; then
        pre_video_thumb="$(extract_video_thumbnail "$imgpath" || true)"
    fi

    if [[ "$mode_flag" == "dark" || "$mode_flag" == "light" ]]; then
        local imgdir="$(dirname "$imgpath")"
        local imgbase="$(basename "$imgpath")"
        local imgname="${imgbase%.*}"
        local imgext="${imgbase##*.}"

        local stripped_name="${imgname%-dark}"
        stripped_name="${stripped_name%-light}"

        local new_imgpath="${imgdir}/${stripped_name}-${mode_flag}.${imgext}"
        local new_stripped_imgpath="${imgdir}/${stripped_name}.${imgext}"

        if [[ -f "$new_imgpath" ]]; then
            imgpath="$new_imgpath"
        elif [[ -f "$new_stripped_imgpath" ]]; then
            imgpath="$new_stripped_imgpath"
        fi
    fi

    switch "$imgpath" "$mode_flag" "$type_flag" "$color_flag" "$color" "$colors_only_flag" "$colors_lock_flag" "$requested_type"
}

main "$@"