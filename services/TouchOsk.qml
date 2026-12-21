pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions

Singleton {
    id: root

    property bool autoOpened: false
    property double lastManualHideMs: 0
    property double lastTouchMs: 0
    property double suppressUntilMs: 0
    property real lastTouchNormX: 0.5
    property real lastTouchNormY: 0.5
    property bool watcherUnavailable: false
    property int _retries: 0

    readonly property bool enabled: TabletMode.enabled && ((Config.options?.osk?.autoShowOnTouch ?? true) || (Config.options?.osk?.edgeGestures ?? true))
    onEnabledChanged: {
        if (root.enabled) {
            root._retries = 0;
            root.watcherUnavailable = false;
        } else {
            restartTimer.stop();
            pendingShowTimer.stop();
            hideDebounceTimer.stop();
            root.lastTouchMs = 0;
            if (root.autoOpened && GlobalStates.oskOpen) {
                GlobalStates.oskOpen = false;
            }
            root.autoOpened = false;
        }
    }
    readonly property string watcherPath: FileUtils.trimFileProtocol(Quickshell.shellPath("scripts/touch/touch_osk_watcher"))

    function init() {
        // Ensures the singleton is instantiated on startup.
    }

    function wasRecentTouch(windowMs) {
        if (!root.enabled || root.lastTouchMs <= 0) return false;
        return (Date.now() - root.lastTouchMs) <= (windowMs ?? 700);
    }

    function suppressBriefly(ms) {
        const until = Date.now() + (ms ?? 900);
        if (until > root.suppressUntilMs) {
            root.suppressUntilMs = until;
        }
        pendingShowTimer.stop();
    }

    function isTelegramActive() {
        const win = HyprlandData.clientForToplevel(ToplevelManager.activeToplevel);
        const cls = (win?.class || ToplevelManager.activeToplevel?.appId || "").toLowerCase();
        return cls.includes("telegram") || cls.includes("ayugram");
    }

    function scheduleAutoShow(delayMs) {
        if (!root.enabled || !(Config.options?.osk?.autoShowOnTouch ?? true)) return;
        if (GlobalStates.screenLocked) return;
        if (Date.now() < root.suppressUntilMs) return;
        hideDebounceTimer.stop();
        pendingShowTimer.interval = delayMs;
        pendingShowTimer.restart();
    }

    function getActiveMonitor() {
        const mons = HyprlandData.monitors ?? [];
        return mons.find(m => m.focused) ?? mons[0] ?? null;
    }

    function transformNorm(nx, ny, transform) {
        const t = ((transform ?? 0) % 4 + 4) % 4;
        switch (t) {
        case 1: return { x: ny, y: 1.0 - nx };
        case 2: return { x: 1.0 - nx, y: 1.0 - ny };
        case 3: return { x: 1.0 - ny, y: nx };
        default: return { x: nx, y: ny };
        }
    }

    function screenCoords(nx, ny) {
        const mon = root.getActiveMonitor();
        const t = mon?.transform ?? 0;
        const rot = root.transformNorm(nx, ny, t);
        const scale = (mon?.scale && mon.scale > 0) ? mon.scale : 1.0;
        const rawW = mon?.width ?? (Quickshell.screens[0]?.width ?? 1600) * scale;
        const rawH = mon?.height ?? (Quickshell.screens[0]?.height ?? 1000) * scale;
        const logicalW = ((t % 2) === 1 ? rawH : rawW) / scale;
        const logicalH = ((t % 2) === 1 ? rawW : rawH) / scale;
        const offX = mon?.x ?? 0;
        const offY = mon?.y ?? 0;
        return {
            x: offX + rot.x * logicalW,
            y: offY + rot.y * logicalH,
            nx: rot.x,
            ny: rot.y,
            screenW: logicalW,
            screenH: logicalH
        };
    }

    function touchHitsInput(nx, ny, hasRect, rx, ry, rw, rh, surrLen, isNewActivation) {
        const pt = root.screenCoords(nx, ny);

        // Ignore taps inside the Bar area
        if (!Config.options.bar.vertical) {
            const barH = Appearance.sizes.barHeight + 8;
            const localY = pt.ny * pt.screenH;
            if (Config.options.bar.bottom) {
                if (localY >= pt.screenH - barH) return false;
            } else {
                if (localY <= barH) return false;
            }
        }

        const win = HyprlandData.clientForToplevel(ToplevelManager.activeToplevel);
        const cls = (win?.class || ToplevelManager.activeToplevel?.appId || "").toLowerCase();
        const isTelegram = cls.includes("telegram") || cls.includes("ayugram");
        const hasWin = !!(win && win.at && win.size);
        const relX = hasWin ? (pt.x - win.at[0]) : (pt.nx * pt.screenW);
        const relY = hasWin ? (pt.y - win.at[1]) : (pt.ny * pt.screenH);
        const winW = hasWin ? win.size[0] : pt.screenW;
        const winH = hasWin ? win.size[1] : pt.screenH;

        // Ignore taps outside the focused window
        if (hasWin && (relX < -8 || relX > winW + 8 || relY < -8 || relY > winH + 8)) {
            return false;
        }

        // Telegram / AyuGram: filter on ALL events (SHOW, RETOUCH, TAP_ACTIVE)
        // because switching chats while a composer is already IME-active triggers TAP_ACTIVE/RETOUCH.
        if (isTelegram) {
            const inTopSearch = relY <= 82;
            if (!inTopSearch) {
                if (winW > 700) {
                    // Wide two-pane layout: left chat-list / folders rail
                    if (relY < winH - 125 && relX < Math.min(440, winW * 0.44)) {
                        return false;
                    }
                    if (relY >= winH - 125 && relX < Math.min(280, winW * 0.28)) {
                        return false;
                    }
                } else {
                    // Narrow single-pane layout: ignore middle list taps without input rect
                    if (relY < winH - 125 && !hasRect) {
                        return false;
                    }
                }
                // While IME is already active, ignore taps anywhere in the middle chat/message area
                if (!isNewActivation && relY < winH - 125) {
                    return false;
                }
            }
        }

        if (hasWin) {
            // Browsers: tapping the top tab strip / "+" new tab button auto-focuses the URL bar
            if (isNewActivation && (cls.includes("firefox") || cls.includes("chrome") || cls.includes("chromium") || cls.includes("brave") || cls.includes("zen"))) {
                if (relY < 42) {
                    return false;
                }
            }

            if (hasRect && (rx > 0 || ry > 0 || rw > 0 || rh > 0)) {
                const topTol = (ry < 110) ? 14 : 38;
                const botTol = (ry < 110) ? 38 : 95;
                if (relY < (ry - topTol) || relY > (ry + Math.max(rh, 24) + botTol)) {
                    return false;
                }
                // Reject left-pane taps (e.g. chat list) when an empty bottom composer sits to the right
                if (surrLen === 0 && rx > 80 && relX < (rx - 60)) {
                    return false;
                }
            }
        }
        return true;
    }

    function requestFromTouch() {
        if (!root.enabled || !(Config.options?.osk?.autoShowOnTouch ?? true)) return;
        if (GlobalStates.screenLocked) return;
        pendingShowTimer.stop();
        hideDebounceTimer.stop();
        root.autoOpened = true;
        if (!GlobalStates.oskOpen) {
            GlobalStates.oskOpen = true;
        }
    }

    function notifyManualHide() {
        root.lastManualHideMs = Date.now();
        root.autoOpened = false;
        pendingShowTimer.stop();
        hideDebounceTimer.stop();
    }

    Connections {
        target: Hyprland
        enabled: root.enabled && WM.compositor === "hyprland"
        function onRawEvent(event) {
            const name = event.name;
            // Suppress auto-OSK when switching chats (Telegram), opening tabs (browser), or changing active window
            if (name === "activewindow" || name === "activewindowv2") {
                root.suppressBriefly(500);
            } else if (name === "windowtitle" || name === "windowtitlev2") {
                root.suppressBriefly(400);
            }
        }
    }

    Connections {
        target: GlobalStates
        function onOskOpenChanged() {
            if (!GlobalStates.oskOpen) {
                hideDebounceTimer.stop();
                root.autoOpened = false;
            }
        }
        function onScreenLockedChanged() {
            if (GlobalStates.screenLocked) {
                pendingShowTimer.stop();
                hideDebounceTimer.stop();
                root.autoOpened = false;
                if (GlobalStates.oskOpen) {
                    GlobalStates.oskOpen = false;
                }
            }
        }
    }

    Timer {
        id: pendingShowTimer
        interval: 55
        repeat: false
        onTriggered: {
            if (!root.enabled || !(Config.options?.osk?.autoShowOnTouch ?? true)) return;
            if (GlobalStates.screenLocked) return;
            if (Date.now() < root.suppressUntilMs) return;
            hideDebounceTimer.stop();
            root.autoOpened = true;
            GlobalStates.oskOpen = true;
        }
    }

    Timer {
        id: hideDebounceTimer
        interval: 220
        repeat: false
        onTriggered: {
            if (root.autoOpened && GlobalStates.oskOpen) {
                GlobalStates.oskOpen = false;
            }
            root.autoOpened = false;
        }
    }

    Timer {
        id: restartTimer
        interval: 5000
        repeat: false
        onTriggered: {
            if (Config.ready && root.enabled && !root.watcherUnavailable && root._retries < 3 && !watcherProc.running) {
                watcherProc.running = true;
            }
        }
    }

    Process {
        id: watcherProc
        running: Config.ready && root.enabled && !root.watcherUnavailable
        command: [root.watcherPath]
        stdout: SplitParser {
            onRead: line => {
                const msg = line.trim();
                if (!msg) return;
                const parts = msg.split(" ");
                const cmd = parts[0];

                if (cmd === "TOUCH_DOWN" && parts.length >= 3) {
                    root.lastTouchMs = Date.now();
                    root.lastTouchNormX = parseFloat(parts[1]);
                    root.lastTouchNormY = parseFloat(parts[2]);
                } else if (cmd === "SHOW" && parts.length >= 9) {
                    if (!root.enabled || !(Config.options?.osk?.autoShowOnTouch ?? true)) return;
                    if (GlobalStates.screenLocked) return;
                    if (Date.now() < root.suppressUntilMs) return;
                    const nx = parseFloat(parts[1]);
                    const ny = parseFloat(parts[2]);
                    const hasRect = parts[3] === "1";
                    const rx = parseInt(parts[4]);
                    const ry = parseInt(parts[5]);
                    const rw = parseInt(parts[6]);
                    const rh = parseInt(parts[7]);
                    const surrLen = parseInt(parts[8]);
                    if (root.touchHitsInput(nx, ny, hasRect, rx, ry, rw, rh, surrLen, true)) {
                        root.scheduleAutoShow(root.isTelegramActive() ? 90 : 45);
                    }
                } else if ((cmd === "RETOUCH" || cmd === "TAP_ACTIVE") && parts.length >= 9) {
                    if (!root.enabled || !(Config.options?.osk?.autoShowOnTouch ?? true)) return;
                    if (GlobalStates.screenLocked || GlobalStates.oskOpen) return;
                    if (Date.now() < root.suppressUntilMs) return;
                    if ((Date.now() - root.lastManualHideMs) <= 750) return;
                    const nx = parseFloat(parts[1]);
                    const ny = parseFloat(parts[2]);
                    const hasRect = parts[3] === "1";
                    const rx = parseInt(parts[4]);
                    const ry = parseInt(parts[5]);
                    const rw = parseInt(parts[6]);
                    const rh = parseInt(parts[7]);
                    const surrLen = parseInt(parts[8]);
                    if (root.touchHitsInput(nx, ny, hasRect, rx, ry, rw, rh, surrLen, false)) {
                        root.scheduleAutoShow(root.isTelegramActive() ? 95 : 70);
                    }
                } else if (cmd === "HIDE") {
                    pendingShowTimer.stop();
                    if (root.autoOpened && GlobalStates.oskOpen) {
                        hideDebounceTimer.restart();
                    }
                } else if (cmd === "UNAVAILABLE") {
                    root.watcherUnavailable = true;
                }
            }
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 2) {
                root.watcherUnavailable = true;
                return;
            }
            if (Config.ready && root.enabled && !root.watcherUnavailable && root._retries < 3) {
                root._retries++;
                restartTimer.restart();
            }
        }
    }
}
