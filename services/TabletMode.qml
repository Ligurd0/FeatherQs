pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.modules.common.functions
import qs.services

/**
 * Manages Tablet Mode: screen auto-rotation (iio-sensor-proxy / auto-rotate.sh)
 * and all touchscreen shell features (touch_osk_watcher, auto-OSK, edge gestures,
 * touch popup pinning, and touch-only handlers). When disabled, zero background
 * touch/sensor processes or edge-gesture Wayland surfaces run.
 */
Singleton {
    id: root

    property bool enabled: false
    readonly property bool available: true
    readonly property bool autoRotateAvailable: WM.compositor === "hyprland"
    property bool _initialized: false
    property bool _pendingStart: false
    readonly property string scriptPath: FileUtils.trimFileProtocol(Directories.config) + "/hypr/custom/scripts/auto-rotate.sh"
    readonly property string pendingFile: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/auto-rotate.pending"

    function init() {
        root._initialized = true;
        if (Persistent.ready) {
            root._applyState(Boolean(Persistent.states.tabletMode.enabled));
        }
    }

    function _stopProcesses() {
        root._pendingStart = false;
        rotateProc.running = false;
        cleanupProc.running = false;
        cleanupProc.command = [
            "sh", "-c",
            'pkill -x monitor-sensor 2>/dev/null || true; pkill -f "/[a]uto-rotate\\.sh" 2>/dev/null || true; rm -f "$1"',
            "_", root.pendingFile
        ];
        cleanupProc.running = true;
    }

    function _applyState(active) {
        const want = Boolean(active);
        root.enabled = want;
        if (want && root.autoRotateAvailable) {
            root._pendingStart = true;
            rotateProc.running = false;
            cleanupProc.running = false;
            cleanupProc.command = [
                "sh", "-c",
                'pkill -x monitor-sensor 2>/dev/null || true; pkill -f "/[a]uto-rotate\\.sh" 2>/dev/null || true; rm -f "$1"',
                "_", root.pendingFile
            ];
            cleanupProc.running = true;
        } else {
            root._stopProcesses();
        }
    }

    function setEnabled(active) {
        const next = Boolean(active);
        Persistent.states.tabletMode.enabled = next;
        root._applyState(next);
        if (!next) {
            root.resetNormalIfRotated();
        }
    }

    function toggle() {
        root.setEnabled(!root.enabled);
    }

    function resetNormal() {
        if (!root.autoRotateAvailable) return;
        Quickshell.execDetached([
            "sh", "-c",
            'scale=$(hyprctl monitors | awk \'/Monitor eDP-1/{m=1;next}/^Monitor /{m=0}m&&$1=="scale:"{print $2;exit}\'); scale=${scale:-1.8}; hyprctl eval "hl.monitor({ output = \\"eDP-1\\", scale = $scale, position = \\"0x0\\", transform = 0 }); hl.config({ input = { touchdevice = { transform = 0, output = \\"eDP-1\\" }, tablet = { transform = 0, output = \\"eDP-1\\" } } })" >/dev/null 2>&1'
        ]);
    }

    function resetNormalIfRotated() {
        if (!root.autoRotateAvailable) return;
        Quickshell.execDetached([
            "sh", "-c",
            'read -r scale tr <<EOF\n$(hyprctl monitors | awk \'/Monitor eDP-1/{m=1;next}/^Monitor /{m=0}m&&$1=="scale:"{s=$2}m&&$1=="transform:"{t=$2}END{print (s?s:1.8), (t?t:0)}\')\nEOF\nif [ "${tr:-0}" != "0" ]; then hyprctl eval "hl.monitor({ output = \\"eDP-1\\", scale = ${scale:-1.8}, position = \\"0x0\\", transform = 0 }); hl.config({ input = { touchdevice = { transform = 0, output = \\"eDP-1\\" }, tablet = { transform = 0, output = \\"eDP-1\\" } } })" >/dev/null 2>&1; fi'
        ]);
    }

    IpcHandler {
        target: "tabletMode"

        function toggle(): void {
            root.toggle();
        }
        function enable(): void {
            root.setEnabled(true);
        }
        function disable(): void {
            root.setEnabled(false);
        }
    }

    Connections {
        target: Persistent
        function onReadyChanged() {
            if (Persistent.ready) {
                root._applyState(Boolean(Persistent.states.tabletMode.enabled));
            }
        }
    }

    Component.onCompleted: {
        if (Persistent.ready) {
            root._applyState(Boolean(Persistent.states.tabletMode.enabled));
        }
    }

    Process {
        id: cleanupProc
        running: false
        onExited: {
            if (root._pendingStart && root.enabled && root.autoRotateAvailable) {
                root._pendingStart = false;
                rotateProc.running = true;
            }
        }
    }

    Process {
        id: rotateProc
        running: false
        command: [root.scriptPath]
    }
}
