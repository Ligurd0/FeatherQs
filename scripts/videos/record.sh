#!/usr/bin/env bash
export LC_NUMERIC=C  # EPOCHREALTIME / awk must use "." as decimal separator
CONFIG_FILE="$HOME/.config/illogical-impulse/config.json"
JSON_PATH=".screenRecord.savePath"
CUSTOM_PATH=$(jq -r "$JSON_PATH" "$CONFIG_FILE" 2>/dev/null)
RECORDING_DIR=""
if [[ -n "$CUSTOM_PATH" ]]; then
    RECORDING_DIR="$CUSTOM_PATH"
else
    RECORDING_DIR="$HOME/Videos"
fi

set_recording_state() {
    local state=$1
    local STATE_FILE="$HOME/.local/state/quickshell/states.json"
    local tmp=$(mktemp)
    jq ".record.enable = $state" "$STATE_FILE" > "$tmp" && mv "$tmp" "$STATE_FILE"
}

getdate() {
    date '+%Y-%m-%d_%H.%M.%S'
}
default_sink_monitor() {
    local sink
    sink="$(pactl get-default-sink 2>/dev/null)"
    [[ -n "$sink" ]] && echo "${sink}.monitor"
}

default_microphone() {
    local source
    source="$(pactl get-default-source 2>/dev/null)"
    if [[ -n "$source" && "$source" != *.monitor ]]; then
        echo "$source"
    fi
}

MIX_MODULES=()
cleanup_audio() {
    for module in "${MIX_MODULES[@]}"; do
        pactl unload-module "$module" >/dev/null 2>&1
    done
    MIX_MODULES=()
}

AUDIO_SOURCE=""
build_audio_source() {
    local want_system=$1 want_mic=$2 system_source mic_source
    AUDIO_SOURCE=""
    system_source=""
    mic_source=""
    [[ $want_system -eq 1 ]] && system_source="$(default_sink_monitor)"
    if [[ $want_mic -eq 1 ]]; then
        mic_source="$(default_microphone)"
        if [[ -z "$mic_source" ]]; then
            notify-send "No microphone found" "Recording without microphone" -a 'Recorder' & disown
        fi
    fi

    if [[ -n "$system_source" && -n "$mic_source" ]]; then
        local mix="qs_record_mix" module
        module=$(pactl load-module module-null-sink sink_name="$mix" sink_properties=device.description=QuickshellRecordMix) || return
        MIX_MODULES+=("$module")
        module=$(pactl load-module module-loopback source="$system_source" sink="$mix" latency_msec=30) && MIX_MODULES+=("$module")
        module=$(pactl load-module module-loopback source="$mic_source" sink="$mix" latency_msec=30) && MIX_MODULES+=("$module")
        AUDIO_SOURCE="${mix}.monitor"
    elif [[ -n "$system_source" ]]; then
        AUDIO_SOURCE="$system_source"
    elif [[ -n "$mic_source" ]]; then
        AUDIO_SOURCE="$mic_source"
    fi
}

toggle_microphone() {
    local mic
    mic="$(default_microphone)"
    if [[ -z "$mic" ]]; then
        notify-send "No microphone found" "Nothing to mute" -a 'Recorder' & disown
        exit 1
    fi
    pactl set-source-mute "$mic" toggle
    if pactl get-source-mute "$mic" | grep -q yes; then
        notify-send "Microphone muted" -a 'Recorder' & disown
    else
        notify-send "Microphone on" -a 'Recorder' & disown
    fi
}

detect_compositor() {
    local combined
    combined="$(echo "${XDG_CURRENT_DESKTOP:-} ${XDG_SESSION_DESKTOP:-}" | tr '[:upper:]' '[:lower:]')"
    if [[ "$combined" == *"niri"* ]]; then
        echo "niri"
    elif [[ "$combined" == *"hyprland"* ]]; then
        echo "hyprland"
    else
        echo "unknown"
    fi
}

getactivemonitor() {
    if [[ "$(detect_compositor)" == "niri" ]]; then
        niri msg -j workspaces | jq -r '.[] | select(.is_focused == true) | .output'
    else
        hyprctl monitors -j | jq -r '.[] | select(.focused == true) | .name'
    fi
}

# Exact Tanner Helland CTM formula matching hyprsunset (Hyprsunset.cpp:48-67).
# Outputs "identity" when neutral, otherwise "R G B" diagonal multipliers.
get_hyprsunset_ctm() {
    if [[ "$(detect_compositor)" != "hyprland" ]]; then
        echo "identity"
        return
    fi
    if ! pgrep -x hyprsunset >/dev/null 2>&1; then
        echo "identity"
        return
    fi
    # Night light "off" in the shell = `hyprctl hyprsunset identity` (temperature value is kept!)
    local ident
    ident="$(hyprctl hyprsunset identity get 2>/dev/null | tr -d '[:space:]')"
    if [[ "$ident" == "true" ]]; then
        echo "identity"
        return
    fi
    local temp gamma
    temp="$(hyprctl hyprsunset temperature 2>/dev/null | tr -d '[:space:]')"
    gamma="$(hyprctl hyprsunset gamma 2>/dev/null | tr -d '[:space:]')"
    [[ "$temp" =~ ^[0-9]+(\.[0-9]+)?$ ]] || temp="6500"
    [[ "$gamma" =~ ^[0-9]+(\.[0-9]+)?$ ]] || gamma="100"

    awk -v temp="$temp" -v gamma="$gamma" '
        BEGIN {
            dt = temp - 6500.0; if (dt < 0) dt = -dt;
            dg = gamma - 100.0; if (dg < 0) dg = -dg;
            if (dt < 1.0 && dg < 0.5) {
                print "identity";
                exit;
            }
            t = temp / 100.0;
            g_scale = gamma / 100.0;
            if (g_scale < 0.05) g_scale = 0.05;
            if (g_scale > 1.0) g_scale = 1.0;
            if (t <= 66.0) {
                r = 255.0;
                g = 99.4708025861 * log(t) - 161.1195681661;
                if (t <= 19.0) b = 0.0;
                else b = 138.5177312231 * log(t - 10.0) - 305.0447927307;
            } else {
                r = 329.698727446 * ((t - 60.0) ^ -0.1332047592);
                g = 288.1221695283 * ((t - 60.0) ^ -0.0755148492);
                b = 255.0;
            }
            if (r < 0) r = 0; else if (r > 255) r = 255;
            if (g < 0) g = 0; else if (g > 255) g = 255;
            if (b < 0) b = 0; else if (b > 255) b = 255;
            printf "%.6f %.6f %.6f\n", (r / 255.0) * g_scale, (g / 255.0) * g_scale, (b / 255.0) * g_scale;
        }
    '
}

align_region_even() {
    local reg="$1"
    if [[ "$reg" =~ ^([0-9]+),([0-9]+)[[:space:]]+([0-9]+)x([0-9]+)$ ]]; then
        local x="${BASH_REMATCH[1]}" y="${BASH_REMATCH[2]}" w="${BASH_REMATCH[3]}" h="${BASH_REMATCH[4]}"
        w=$(( (w / 2) * 2 ))
        h=$(( (h / 2) * 2 ))
        (( w < 2 )) && w=2
        (( h < 2 )) && h=2
        echo "${x},${y} ${w}x${h}"
    else
        echo "$reg"
    fi
}

pick_vaapi_device() {
    local dev=""
    if [[ -r /dev/dri/renderD128 && -w /dev/dri/renderD128 ]]; then
        dev="/dev/dri/renderD128"
    else
        for cand in /dev/dri/renderD*; do
            if [[ -r "$cand" && -w "$cand" ]]; then
                dev="$cand"
                break
            fi
        done
    fi
    [[ -z "$dev" ]] && return 0

    if command -v vainfo >/dev/null 2>&1; then
        local info
        info="$(vainfo --display drm --device "$dev" 2>/dev/null || true)"
        if grep -qE "VAProfileH264(High|Main)[[:space:]]*:[[:space:]]*VAEntrypointEncSliceLP" <<< "$info"; then
            echo "$dev lp"
            return 0
        fi
        if grep -qE "VAProfileH264(High|Main)[[:space:]]*:[[:space:]]*VAEntrypointEncSlice" <<< "$info"; then
            echo "$dev std"
            return 0
        fi
        return 0
    fi
    echo "$dev std"
}

mkdir -p "$RECORDING_DIR"
cd "$RECORDING_DIR" || exit

ARGS=("$@")
MANUAL_REGION=""
SOUND_FLAG=0
MIC_FLAG=0
FULLSCREEN_FLAG=0
for ((i=0;i<${#ARGS[@]};i++)); do
    if [[ "${ARGS[i]}" == "--region" ]]; then
        if (( i+1 < ${#ARGS[@]} )); then
            MANUAL_REGION="${ARGS[i+1]}"
        else
            notify-send "Recording cancelled" "No region specified for --region" -a 'Recorder' & disown
            exit 1
        fi
    elif [[ "${ARGS[i]}" == "--sound" ]]; then
        SOUND_FLAG=1
    elif [[ "${ARGS[i]}" == "--mic" ]]; then
        MIC_FLAG=1
    elif [[ "${ARGS[i]}" == "--fullscreen" ]]; then
        FULLSCREEN_FLAG=1
    elif [[ "${ARGS[i]}" == "--toggle-mic" ]]; then
        toggle_microphone
        exit 0
    fi
done

if pgrep wf-recorder > /dev/null; then
    notify-send "Recording Stopped" "Stopped" -a 'Recorder' &
    pkill -INT wf-recorder &
    set_recording_state false
else
    if [[ $FULLSCREEN_FLAG -eq 0 ]]; then
        if [[ -n "$MANUAL_REGION" ]]; then
            region="$MANUAL_REGION"
        else
            if ! region="$(slurp 2>&1)"; then
                notify-send "Recording cancelled" "Selection was cancelled" -a 'Recorder' & disown
                exit 1
            fi
        fi
    fi

    trap cleanup_audio EXIT
    build_audio_source "$SOUND_FLAG" "$MIC_FLAG"

    OUT_NAME="recording_$(getdate).mp4"
    OUT_FILE="./${OUT_NAME}"
    RECORDER_ARGS=(-f "$OUT_FILE")

    ctm="$(get_hyprsunset_ctm)"
    vaapi_info="$(pick_vaapi_device)"
    TIMELINE_POST=0

    if [[ -n "$vaapi_info" ]]; then
        read -r vaapi_dev vaapi_mode <<< "$vaapi_info"
        VA_SCALE="scale_vaapi=format=nv12:out_color_matrix=bt709:out_range=limited:out_color_primaries=bt709:out_color_transfer=bt709"
        RECORDER_ARGS+=(-c h264_vaapi -d "$vaapi_dev")
        if [[ "$vaapi_mode" == "lp" ]]; then
            RECORDER_ARGS+=(-p low_power=1 -p rc_mode=CQP -p qp=18)
        else
            RECORDER_ARGS+=(-p rc_mode=CQP -p qp=18)
        fi
        RECORDER_ARGS+=(-p color_range=tv -p colorspace=bt709 -p color_primaries=bt709 -p color_trc=bt709)
        RECORDER_ARGS+=(-F "$VA_SCALE")
        if [[ "$(detect_compositor)" == "hyprland" ]]; then
            # Night light (hyprsunset CTM) is applied after screencopy, so it is
            # never captured. Record zero-copy on the GPU and log every night-light
            # change; the tint is re-applied per time segment after stopping.
            TIMELINE_POST=1
            RAW_FILE="./.${OUT_NAME%.mp4}.raw.mp4"
            TIMELINE_FILE="./.${OUT_NAME%.mp4}.ctm"
            RECORDER_ARGS[1]="$RAW_FILE"
        fi
    else
        SW_SCALE="scale=in_range=full:out_range=limited:out_color_matrix=bt709,format=yuv420p"
        RECORDER_ARGS+=(-c libx264 --pixel-format yuv420p -p preset=ultrafast -p crf=20 -p color_range=tv -p colorspace=bt709 -p color_primaries=bt709 -p color_trc=bt709)
        if [[ "$ctm" == "identity" ]]; then
            RECORDER_ARGS+=(-F "$SW_SCALE")
        else
            read -r r_m g_m b_m <<< "$ctm"
            RECORDER_ARGS+=(-F "lutrgb=r='val*${r_m}':g='val*${g_m}':b='val*${b_m}',${SW_SCALE}")
        fi
    fi

    if [[ $FULLSCREEN_FLAG -eq 1 ]]; then
        RECORDER_ARGS+=(-o "$(getactivemonitor)")
    else
        region="$(align_region_even "$region")"
        RECORDER_ARGS+=(--geometry "$region")
    fi
    if [[ -n "$AUDIO_SOURCE" ]]; then
        RECORDER_ARGS+=("--audio=$AUDIO_SOURCE")
    fi

    notify-send "Starting recording" "$OUT_NAME" -a 'Recorder' & disown
    set_recording_state true

    MONITOR_PID=""
    if [[ $TIMELINE_POST -eq 1 ]]; then
        T0="$EPOCHREALTIME"
        echo "0 $ctm" > "$TIMELINE_FILE"
        (
            # Cheap poll (one hyprctl call per tick) only while recording
            last_raw=""
            while sleep 0.25; do
                raw="$(hyprctl hyprsunset identity get 2>/dev/null)"
                [[ "$raw" != *true* ]] && raw="$raw $(hyprctl hyprsunset temperature 2>/dev/null) $(hyprctl hyprsunset gamma 2>/dev/null)"
                [[ -z "$last_raw" ]] && { last_raw="$raw"; continue; }
                if [[ "$raw" != "$last_raw" ]]; then
                    last_raw="$raw"
                    now="$EPOCHREALTIME"
                    echo "$(awk -v a="$now" -v b="$T0" 'BEGIN { printf "%.3f", a - b }') $(get_hyprsunset_ctm)" >> "$TIMELINE_FILE"
                fi
            done
        ) &
        MONITOR_PID=$!
        trap 'kill "$MONITOR_PID" 2>/dev/null; cleanup_audio' EXIT
    fi

    wf-recorder "${RECORDER_ARGS[@]}"
    T_STOP="$EPOCHREALTIME"
    [[ -n "$MONITOR_PID" ]] && kill "$MONITOR_PID" 2>/dev/null
    set_recording_state false

    if [[ $TIMELINE_POST -eq 1 && -s "$RAW_FILE" ]]; then
        # Align wall clock with video time: the recording ends at T_STOP, so the
        # wf-recorder start-up delay = (T_STOP - T0) - video duration.
        dur="$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$RAW_FILE" 2>/dev/null)"
        [[ "$dur" =~ ^[0-9.]+$ ]] || dur="0"
        tint_filters="$(awk -v t0="$T0" -v ts="$T_STOP" -v dur="$dur" '
            {
                t[NR] = $1; c[NR] = $2; r[NR] = $2; g[NR] = $3; b[NR] = $4
            }
            END {
                off = (ts - t0) - dur; if (off < 0 || dur <= 0) off = 0
                out = ""
                for (i = 1; i <= NR; i++) {
                    if (c[i] == "identity") continue
                    s = t[i] - off; if (s < 0) s = 0
                    e = (i < NR) ? t[i + 1] - off : 1e9
                    if (e <= s) continue
                    f = sprintf("lutrgb=r=val*%s:g=val*%s:b=val*%s:enable=between(t\\,%.3f\\,%.3f)", r[i], g[i], b[i], s, e)
                    out = (out == "") ? f : out "," f
                }
                print out
            }' "$TIMELINE_FILE")"

        if [[ -z "$tint_filters" ]]; then
            # Night light was off the whole time: the GPU recording is already final
            mv -f "$RAW_FILE" "$OUT_FILE"
        else
            TMP_OUT="./.${OUT_NAME%.mp4}.part.mp4"
            enc_opts=(-rc_mode CQP -qp 20)
            [[ "$vaapi_mode" == "lp" ]] && enc_opts=(-low_power 1 "${enc_opts[@]}")
            if ffmpeg -y -v error -nostdin \
                -init_hw_device "vaapi=va:$vaapi_dev" -filter_hw_device va \
                -hwaccel vaapi -hwaccel_device va -hwaccel_output_format vaapi \
                -i "$RAW_FILE" \
                -vf "scale_vaapi=format=bgra:out_range=full,hwdownload,format=bgra,${tint_filters},hwupload,${VA_SCALE}" \
                -c:v h264_vaapi "${enc_opts[@]}" -c:a copy \
                -color_range tv -colorspace bt709 -color_primaries bt709 -color_trc bt709 \
                -movflags +faststart "$TMP_OUT"; then
                mv -f "$TMP_OUT" "$OUT_FILE"
                rm -f "$RAW_FILE"
            else
                rm -f "$TMP_OUT"
                mv -f "$RAW_FILE" "$OUT_FILE"
            fi
        fi
        rm -f "$TIMELINE_FILE"
        notify-send "Recording saved" "$OUT_NAME" -a 'Recorder' & disown
    fi
fi
