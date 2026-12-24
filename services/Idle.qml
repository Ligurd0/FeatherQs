pragma Singleton
import qs.modules.common
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

/**
 * A nice wrapper for date and time strings.
 */
Singleton {
    id: root

    readonly property string caffeineFlagPath: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickshell-caffeine-active"

    property bool inhibit: false
    property bool _flagInitialized: false
    property bool _lastFlagSent: false

    function setCaffeineFlag(active) {
        if (root._flagInitialized && root._lastFlagSent === active) return;
        root._flagInitialized = true;
        root._lastFlagSent = active;
        Quickshell.execDetached([
            "sh",
            "-c",
            active ? 'touch "$1"' : 'rm -f "$1"',
            "_",
            root.caffeineFlagPath
        ]);
    }

    onInhibitChanged: root.setCaffeineFlag(root.inhibit)

    Connections {
        target: Persistent
        function onReadyChanged() {
            root.inhibit = Persistent.states.idle.inhibit;
        }
    }

    Component.onCompleted: {
        if (Persistent.ready) {
            root.inhibit = Persistent.states.idle.inhibit;
        }
        root.setCaffeineFlag(root.inhibit);
    }

    Component.onDestruction: {
        root.setCaffeineFlag(false);
    }

    function toggleInhibit(active = null) {
        if (active !== null) {
            root.inhibit = active;
        } else {
            root.inhibit = !root.inhibit;
        }
        Persistent.states.idle.inhibit = root.inhibit;
    }

    Process {
        id: lidInhibitorProc
        running: root.inhibit
        stdinEnabled: true
        command: [
            "systemd-inhibit",
            "--what=handle-lid-switch:idle",
            "--who=Quickshell Caffeine",
            "--why=Keep awake mode active",
            "--mode=block",
            "cat"
        ]
    }

    IpcHandler {
        target: "idle"

        function toggle(): void {
            root.toggleInhibit();
        }
        function enable(): void {
            root.toggleInhibit(true);
        }
        function disable(): void {
            root.toggleInhibit(false);
        }
    }

    LazyLoader {
        id: inhibitorLoader
        active: root.inhibit
        component: IdleInhibitor {
            enabled: root.inhibit
            window: PanelWindow {
                implicitWidth: 0
                implicitHeight: 0
                color: "transparent"
                anchors {
                    right: true
                    bottom: true
                }
                mask: Region {
                    item: null
                }
            }
        }
    }
}