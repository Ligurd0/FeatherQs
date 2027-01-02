pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs
import qs.modules.common
import qs.services

Singleton {
    id: root

    readonly property string instantPanelsNs: "^quickshell:(overview|sidebarLeft|sidebarRight|settings|osk)$"
    readonly property string barAndDockNs: "^quickshell:(bar|verticalBar|dock|notificationPopup)$"
    readonly property string noXrayStaticNs: "^quickshell:(background|screenframe|screenCorners)$"
    readonly property string backgroundBlurNs: "^quickshell:backgroundBlur$"
    readonly property string bareShellNs: "^quickshell$"
    readonly property string overlayNs: "^quickshell:overlay$"
    readonly property string antiXrayNs: "^quickshell:(wallpaperSelector|desktopMenu|mediaControls|trayOverflow|equalizer|onScreenDisplay|dropshelf|popup|popupMorph|polkit|session)$"

    readonly property bool transparencyEnabled: Config.options?.appearance?.transparency?.enable ?? false
    readonly property bool liveBackgroundWidgetBlur: WM.compositor === "hyprland"
        && Images.isValidLiveByName(LiveWallpaper.effectiveLivePath)
        && (LiveWallpaper.videoVisible || LiveWallpaper.keepingOutgoingLive || LiveWallpaper.dualLiveHandoffActive)
        && !LiveWallpaper.staticBlurEnabled
        && !LiveWallpaper.freezeStopActive
        && !LiveWallpaper.fullscreenPause
        && !GlobalStates.screenLocked
        && !Collage.enabled
        && !(Config.options?.background?.widgets?.glass?.enable ?? false)
        && (Config.options?.background?.widgets?.blurWidgets ?? false)
        && (Config.options?.background?.widgets?.blurRadius ?? 32) > 0
        && (Config.options?.hyprland?.decoration?.blur?.enabled ?? true)
    readonly property bool liveBackgroundWallBlur: WM.compositor === "hyprland"
        && Images.isValidLiveByName(LiveWallpaper.effectiveLivePath)
        && (LiveWallpaper.videoVisible || LiveWallpaper.keepingOutgoingLive || LiveWallpaper.dualLiveHandoffActive)
        && !LiveWallpaper.staticBlurEnabled
        && !LiveWallpaper.freezeStopActive
        && !LiveWallpaper.fullscreenPause
        && !GlobalStates.screenLocked
        && !Collage.enabled
        && (Config.options?.background?.showBlur ?? false)
        && (Config.options?.background?.blurRadius ?? 32) > 0
        && (Config.options?.hyprland?.decoration?.blur?.enabled ?? true)
    readonly property bool liveBackgroundBlurActive: (root.liveBackgroundWidgetBlur || root.liveBackgroundWallBlur)
        && LiveWallpaper.anyScreenNeedsNativeBlur
    readonly property real liveBlurRadius: {
        const wr = Config.options?.background?.widgets?.blurRadius ?? 32;
        const br = Config.options?.background?.blurRadius ?? 32;
        if (root.liveBackgroundWidgetBlur && root.liveBackgroundWallBlur) return Math.max(wr, br);
        if (root.liveBackgroundWallBlur) return br;
        return wr;
    }
    readonly property var _targetHyprBlur: root._mappedHyprBlurParams(root.liveBlurRadius)
    readonly property int _targetHyprBlurSize: root._targetHyprBlur.size
    readonly property int _targetHyprBlurPasses: root._targetHyprBlur.passes
    property bool _initialized: false
    property var _savedBlurColor: null
    property bool _blurColorNeutralized: false

    function _mappedHyprBlurParams(radius) {
        const r = Math.max(1, Math.min(64, Number(radius) || 32));
        if (r <= 3) return { size: 1, passes: 1 };
        if (r <= 10) return { size: Math.round(1 + (r - 4) * 0.5), passes: 2 };
        if (r <= 42) return { size: Math.round(2 + (r - 11) * (10 / 31)), passes: 3 };
        return { size: Math.round(6 + (r - 43) * (8 / 21)), passes: 4 };
    }

    function load() {
        root._initialized = true;
        root._readSavedBlurColorAndApply();
    }

    function _readSavedBlurColorAndApply() {
        if (WM.compositor !== "hyprland") return;
        if (root._savedBlurColor !== null || root._blurColorNeutralized) {
            root._applyNow();
            return;
        }
        if (readBlurColorProc.running) return;
        readBlurColorProc.running = true;
    }

    function scheduleApply() {
        if (!root._initialized || WM.compositor !== "hyprland") return;
        applyDebounce.restart();
    }

    function _buildLua() {
        const lines = [];
        if (root.transparencyEnabled) {
            lines.push(`hl.layer_rule({ name = "fqs-instant-panels", match = { namespace = "${root.instantPanelsNs}" }, no_anim = true, xray = false, blur = true, ignore_alpha = 0.79 })`);
            lines.push(`hl.layer_rule({ name = "fqs-bar-dock", match = { namespace = "${root.barAndDockNs}" }, xray = false, blur = true, ignore_alpha = 0.79 })`);
        } else {
            lines.push(`hl.layer_rule({ name = "fqs-instant-panels", match = { namespace = "${root.instantPanelsNs}" }, no_anim = true, xray = false, blur = false, ignore_alpha = 1 })`);
            lines.push(`hl.layer_rule({ name = "fqs-bar-dock", match = { namespace = "${root.barAndDockNs}" }, xray = false, blur = false, ignore_alpha = 1 })`);
        }
        lines.push(`hl.layer_rule({ name = "fqs-no-xray-static", match = { namespace = "${root.noXrayStaticNs}" }, xray = false })`);
        if (root.liveBackgroundBlurActive) {
            lines.push(`hl.layer_rule({ name = "fqs-background-blur", match = { namespace = "${root.backgroundBlurNs}" }, no_anim = true, xray = false, blur = true, ignore_alpha = 0.004 })`);
            lines.push(`hl.config({ decoration = { blur = { size = ${root._targetHyprBlurSize}, passes = ${root._targetHyprBlurPasses}, contrast = 1, brightness = 1, vibrancy = 0, vibrancy_darkness = 0, noise = 0 } } })`);
            root._blurColorNeutralized = true;
        } else {
            lines.push(`hl.layer_rule({ name = "fqs-background-blur", match = { namespace = "${root.backgroundBlurNs}" }, no_anim = true, xray = false, blur = false, ignore_alpha = 1 })`);
            if (root._blurColorNeutralized && root._savedBlurColor) {
                const s = root._savedBlurColor;
                const restoreSize = Math.max(1, Math.round(Config.options?.hyprland?.decoration?.blur?.size ?? s.size ?? 1));
                const restorePasses = Math.max(1, Math.round(Config.options?.hyprland?.decoration?.blur?.passes ?? s.passes ?? 3));
                lines.push(`hl.config({ decoration = { blur = { size = ${restoreSize}, passes = ${restorePasses}, contrast = ${s.contrast}, brightness = ${s.brightness}, vibrancy = ${s.vibrancy}, vibrancy_darkness = ${s.vibrancy_darkness}, noise = ${s.noise} } } })`);
                root._blurColorNeutralized = false;
            }
        }
        lines.push(`hl.layer_rule({ name = "fqs-bare-shell", match = { namespace = "${root.bareShellNs}" }, no_anim = true, xray = false, blur = false, ignore_alpha = 1 })`);
        lines.push(`hl.layer_rule({ name = "fqs-overlay", match = { namespace = "${root.overlayNs}" }, no_anim = true, xray = false, blur = false, ignore_alpha = 1 })`);
        lines.push(`hl.layer_rule({ name = "fqs-anti-xray", match = { namespace = "${root.antiXrayNs}" }, xray = false })`);
        return lines.join("; ");
    }

    function _applyNow() {
        if (WM.compositor !== "hyprland") return;
        if (root.liveBackgroundBlurActive && root._savedBlurColor === null && !root._blurColorNeutralized) {
            root._readSavedBlurColorAndApply();
            return;
        }
        applyProc.running = false;
        applyProc.command = ["hyprctl", "eval", root._buildLua()];
        applyProc.running = true;
    }

    Component.onDestruction: {
        if (root._blurColorNeutralized && root._savedBlurColor && WM.compositor === "hyprland") {
            const s = root._savedBlurColor;
            const restoreSize = Math.max(1, Math.round(Config.options?.hyprland?.decoration?.blur?.size ?? s.size ?? 1));
            const restorePasses = Math.max(1, Math.round(Config.options?.hyprland?.decoration?.blur?.passes ?? s.passes ?? 3));
            Quickshell.execDetached([
                "hyprctl", "eval",
                `hl.config({ decoration = { blur = { size = ${restoreSize}, passes = ${restorePasses}, contrast = ${s.contrast}, brightness = ${s.brightness}, vibrancy = ${s.vibrancy}, vibrancy_darkness = ${s.vibrancy_darkness}, noise = ${s.noise} } } })`
            ]);
        }
    }

    onTransparencyEnabledChanged: {
        if (Config.ready) root.scheduleApply();
    }

    onLiveBackgroundBlurActiveChanged: {
        if (Config.ready) root.scheduleApply();
    }

    on_TargetHyprBlurSizeChanged: {
        if (Config.ready && root.liveBackgroundBlurActive) root.scheduleApply();
    }

    on_TargetHyprBlurPassesChanged: {
        if (Config.ready && root.liveBackgroundBlurActive) root.scheduleApply();
    }

    Connections {
        target: Config
        function onReadyChanged() {
            if (Config.ready) root.scheduleApply();
        }
    }

    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name === "configreloaded") {
                root._savedBlurColor = null;
                root._blurColorNeutralized = false;
                if (root._initialized) root._readSavedBlurColorAndApply();
            }
        }
    }

    Timer {
        id: applyDebounce
        interval: 50
        repeat: false
        onTriggered: root._applyNow()
    }

    Process {
        id: readBlurColorProc
        command: ["bash", "-c", "cache=\"${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/fqs-saved-hypr-blur.json\"; cur=$(for k in contrast brightness vibrancy vibrancy_darkness noise; do hyprctl getoption decoration:blur:$k -j; done | jq -s -c 'map({key: (.option | sub(\"^decoration:blur:\"; \"\")), value: .float}) | from_entries'); is_neutral=$(printf '%s' \"$cur\" | jq -r 'if ((.contrast - 1 | fabs) < 0.0001 and (.brightness - 1 | fabs) < 0.0001 and (.vibrancy | fabs) < 0.0001 and (.vibrancy_darkness | fabs) < 0.0001 and (.noise | fabs) < 0.0001) then \"1\" else \"0\" end'); if [ \"$is_neutral\" = \"1\" ] && [ -s \"$cache\" ]; then cat \"$cache\"; else if [ \"$is_neutral\" = \"0\" ]; then printf '%s\\n' \"$cur\" > \"$cache\"; fi; printf '%s\\n' \"$cur\"; fi"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parsed = JSON.parse(text.trim());
                    if (parsed && typeof parsed === "object"
                        && typeof parsed.contrast === "number"
                        && typeof parsed.brightness === "number"
                        && typeof parsed.vibrancy === "number"
                        && typeof parsed.vibrancy_darkness === "number"
                        && typeof parsed.noise === "number") {
                        root._savedBlurColor = parsed;
                    }
                } catch (e) {}
                root._applyNow();
            }
        }
    }

    Process {
        id: applyProc
    }
}
