pragma Singleton
import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland

Singleton {
    id: root

    readonly property string caffeineFlagPath: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickshell-caffeine-active"
    readonly property string caffeineScriptPath: FileUtils.trimFileProtocol(Quickshell.shellPath("scripts/sleep/caffeine_service.sh"))

    property bool inhibit: false
    property bool _syncedWithPersistent: false
    property bool _lastSyncedState: false

    function syncCaffeineService(active) {
        if (root._syncedWithPersistent && root._lastSyncedState === active) return;
        root._syncedWithPersistent = true;
        root._lastSyncedState = active;
        Quickshell.execDetached([
            "bash",
            root.caffeineScriptPath,
            active ? "start" : "stop"
        ]);
    }

    function syncFromPersistent() {
        if (!Persistent.ready) return;
        const desired = !!Persistent.states.idle.inhibit;
        root.inhibit = desired;
        root.syncCaffeineService(desired);
    }

    onInhibitChanged: {
        if (Persistent.ready || root._syncedWithPersistent) {
            root.syncCaffeineService(root.inhibit);
        }
    }

    Connections {
        target: Persistent
        function onReadyChanged() {
            root.syncFromPersistent();
        }
    }

    Connections {
        target: Persistent.states.idle
        function onInhibitChanged() {
            if (Persistent.ready) {
                root.syncFromPersistent();
            }
        }
    }

    Component.onCompleted: {
        root.syncFromPersistent();
    }

    function toggleInhibit(active = null) {
        if (active !== null) {
            root.inhibit = active;
        } else {
            root.inhibit = !root.inhibit;
        }
        Persistent.states.idle.inhibit = root.inhibit;
        root.syncCaffeineService(root.inhibit);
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
                implicitWidth: 1
                implicitHeight: 1
                exclusionMode: ExclusionMode.Ignore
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
