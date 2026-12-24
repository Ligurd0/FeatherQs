pragma ComponentBehavior: Bound
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: root

    required property Component lockSurface
    property alias context: lockContext
    property bool _startupInitDone: false
    property bool _prewarmDone: false
    property bool _sessionLockActive: GlobalStates.screenLocked
    property var _surfacePool: ({})
    readonly property string lockFlagPath: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/quickshell-screen-locked"
    readonly property string autoRotateScript: FileUtils.trimFileProtocol(Directories.config) + "/hypr/custom/scripts/auto-rotate.sh"

    function _poolKey(scr) {
        return scr?.name ?? "__default";
    }

    function acquireSurface(scr) {
        const key = root._poolKey(scr);
        const existing = root._surfacePool[key];
        if (existing) return existing;
        const surf = root.lockSurface.createObject(null);
        if (!surf) return null;
        surf.visible = false;
        const nextPool = Object.assign({}, root._surfacePool);
        nextPool[key] = surf;
        root._surfacePool = nextPool;
        return surf;
    }

    function detachAllSurfaces() {
        const pool = root._surfacePool;
        for (const key in pool) {
            const s = pool[key];
            if (!s) continue;
            if (typeof s.prepareForHide === "function") s.prepareForHide();
            s.visible = false;
            s.anchors.fill = undefined;
            s.parent = null;
        }
    }

    function destroyAllSurfaces() {
        const pool = root._surfacePool;
        root._surfacePool = ({});
        for (const key in pool) {
            const s = pool[key];
            if (!s) continue;
            if (typeof s.prepareForHide === "function") s.prepareForHide();
            s.visible = false;
            s.anchors.fill = undefined;
            s.parent = null;
            s.destroy();
        }
    }

    Timer {
        id: prewarmSurfaceTimer
        interval: 1650
        repeat: false
        running: Config.ready && !root._prewarmDone && !GlobalStates.screenLocked && !GlobalStates.startupLockPending
        onTriggered: {
            if (GlobalStates.screenLocked) return;
            root._prewarmDone = true;
            for (let i = 0; i < Quickshell.screens.length; ++i) {
                const s = root.acquireSurface(Quickshell.screens[i]);
                if (s) s.visible = false;
            }
        }
    }

    function setLockFlag(locked) {
        if (locked) {
            Quickshell.execDetached(["sh", "-c", "touch \"$1\"", "_", root.lockFlagPath]);
        } else {
            Quickshell.execDetached(["sh", "-c", "rm -f \"$1\"", "_", root.lockFlagPath]);
        }
    }

    Timer {
        id: sessionUnlockTimer
        interval: 32
        repeat: false
        onTriggered: {
            if (!GlobalStates.screenLocked) {
                root.detachAllSurfaces();
                root._sessionLockActive = false;
            }
        }
    }

    Timer {
        id: applyPendingRotationTimer
        interval: 350
        repeat: false
        onTriggered: {
            if (TabletMode.enabled && !GlobalStates.screenLocked && WM.compositor === "hyprland") {
                Quickshell.execDetached([root.autoRotateScript, "--apply-pending"]);
            }
        }
    }

    Component.onCompleted: {
        root.setLockFlag(GlobalStates.screenLocked);
        root.initIfReady();
    }
    Component.onDestruction: {
        root.destroyAllSurfaces();
        GlobalStates.sessionLockSecure = false;
    }
    property Component sessionLockSurface: WlSessionLockSurface {
        id: sessionLockSurface
        color: "transparent"

        Item {
            id: surfaceHost
            anchors.fill: parent
            property Item attachedSurface: null
            visible: GlobalStates.screenLocked
        }

        Component.onCompleted: {
            const surf = root.acquireSurface(sessionLockSurface.screen);
            if (surf) {
                surfaceHost.attachedSurface = surf;
                surf.parent = surfaceHost;
                surf.anchors.fill = surfaceHost;
                surf.visible = true;
                if (typeof surf.prepareForShow === "function") surf.prepareForShow();
            }
        }

        Component.onDestruction: {
            const surf = surfaceHost.attachedSurface;
            surfaceHost.attachedSurface = null;
            if (surf && surf.parent === surfaceHost) {
                if (typeof surf.prepareForHide === "function") surf.prepareForHide();
                surf.visible = false;
                surf.anchors.fill = undefined;
                surf.parent = null;
            }
        }

        Loader {
            anchors.fill: parent
            z: 9
            active: Config.options.bar.showFrame
            visible: active
            sourceComponent: Item {
                readonly property real t: Config.options.bar.frameThickness
                readonly property color c: Appearance.getColorFromName(Config.options.bar.frameColor)
                readonly property real innerSize: Math.max(0, Appearance.rounding.screenRounding - t)

                Rectangle { anchors { top: parent.top; left: parent.left; right: parent.right } height: parent.t; color: parent.c }
                Rectangle { anchors { bottom: parent.bottom; left: parent.left; right: parent.right } height: parent.t; color: parent.c }
                Rectangle { anchors { left: parent.left; top: parent.top; bottom: parent.bottom } width: parent.t; color: parent.c }
                Rectangle { anchors { right: parent.right; top: parent.top; bottom: parent.bottom } width: parent.t; color: parent.c }

                RoundCorner { corner: RoundCorner.CornerEnum.TopLeft; implicitSize: parent.innerSize; color: parent.c; anchors { top: parent.top; left: parent.left; topMargin: parent.t; leftMargin: parent.t } }
                RoundCorner { corner: RoundCorner.CornerEnum.TopRight; implicitSize: parent.innerSize; color: parent.c; anchors { top: parent.top; right: parent.right; topMargin: parent.t; rightMargin: parent.t } }
                RoundCorner { corner: RoundCorner.CornerEnum.BottomLeft; implicitSize: parent.innerSize; color: parent.c; anchors { bottom: parent.bottom; left: parent.left; bottomMargin: parent.t; leftMargin: parent.t } }
                RoundCorner { corner: RoundCorner.CornerEnum.BottomRight; implicitSize: parent.innerSize; color: parent.c; anchors { bottom: parent.bottom; right: parent.right; bottomMargin: parent.t; rightMargin: parent.t } }
            }
        }

        Loader {
            anchors.fill: parent
            z: 10
            active: Config.options.bar.cornerStyle !== 5 && Config.options.appearance.fakeScreenRounding > 0
            visible: active
            sourceComponent: Item {
                RoundCorner {
                    corner: RoundCorner.CornerEnum.TopLeft
                    implicitSize: Appearance.rounding.screenRounding
                    color: "#000000"
                    anchors { top: parent.top; left: parent.left }
                }
                RoundCorner {
                    corner: RoundCorner.CornerEnum.TopRight
                    implicitSize: Appearance.rounding.screenRounding
                    color: "#000000"
                    anchors { top: parent.top; right: parent.right }
                }
                RoundCorner {
                    corner: RoundCorner.CornerEnum.BottomLeft
                    implicitSize: Appearance.rounding.screenRounding
                    color: "#000000"
                    anchors { bottom: parent.bottom; left: parent.left }
                }
                RoundCorner {
                    corner: RoundCorner.CornerEnum.BottomRight
                    implicitSize: Appearance.rounding.screenRounding
                    color: "#000000"
                    anchors { bottom: parent.bottom; right: parent.right }
                }
            }
        }
    }

    Process {
        id: unlockKeyringProc
        onExited: (exitCode, exitStatus) => {
            KeyringStorage.fetchKeyringData();
        }
    }
    function unlockKeyring() {
        unlockKeyringProc.exec({
            environment: ({
                "UNLOCK_PASSWORD": lockContext.currentText
            }),
            command: ["bash", "-c", Quickshell.shellPath("scripts/keyring/unlock.sh")]
        })
    }

    // This stores all the information shared between the lock surfaces on each screen.
    // https://github.com/quickshell-mirror/quickshell-examples/tree/master/lockscreen
    LockContext {
        id: lockContext

        Connections {
            target: GlobalStates
            function onScreenLockedChanged() {
                root.setLockFlag(GlobalStates.screenLocked);
                if (GlobalStates.screenLocked) {
                    sessionUnlockTimer.stop();
                    root._sessionLockActive = true;
                    applyPendingRotationTimer.stop();
                    lockContext.reset();
                    lockContext.tryFingerUnlock();
                } else {
                    sessionUnlockTimer.restart();
                    applyPendingRotationTimer.restart();
                }
            }
        }

        Connections {
            target: SleepTransition
            function onAboutToSleep() {
                root.setLockFlag(true);
                lockContext.prepareForSleep();
            }
            function onWokeFromSleep() {
                if (GlobalStates.screenLocked) {
                    lockContext.handleWakeFromSleep();
                }
            }
        }

        Connections {
            target: Hyprland
            enabled: GlobalStates.screenLocked
            function onRawEvent(event) {
                if (["monitoradded", "monitoraddedv2", "focusedmon", "focusedmonv2"].includes(event.name)) {
                    lockContext.shouldReFocus();
                }
            }
        }

        onUnlocked: (targetAction) => {
            // Perform the target action if it's not just unlocking
            if (targetAction == LockContext.ActionEnum.Poweroff) {
                Session.poweroff();
                return;
            } else if (targetAction == LockContext.ActionEnum.Reboot) {
                Session.reboot();
                return;
            }

            // Unlock the keyring if configured to do so
            if (Config.options.lock.security.unlockKeyring) root.unlockKeyring(); // Async

            // Unlock the screen before exiting, or the compositor will display a
            // fallback lock you can't interact with.
            GlobalStates.screenLocked = false;

            // Reset
            lockContext.reset();

            // Post-unlock actions
            if (lockContext.alsoInhibitIdle) {
                lockContext.alsoInhibitIdle = false;
                Idle.toggleInhibit(true);
            }
        }
    }

    WlSessionLock {
        id: lock
        locked: root._sessionLockActive
        surface: root.sessionLockSurface
        onSecureChanged: {
            GlobalStates.sessionLockSecure = lock.secure;
            if (lock.secure) GlobalStates.startupLockPending = false;
        }
    }

    function lock() {
        if (Config.options.lock.useHyprlock) {
            Quickshell.execDetached(["bash", "-c", "pidof hyprlock || hyprlock"]);
            return;
        }
        if (GlobalStates.screenLocked) return;
        root.setLockFlag(true);
        LiveWallpaper.prepareForLock(() => {
            GlobalStates.screenLocked = true;
        });
    }

    Connections {
        target: GlobalStates
        function onLockRequested() {
            root.lock();
        }
    }

    IpcHandler {
        target: "lock"

        function activate(): void {
            root.lock();
        }
        function focus(): void {
            lockContext.shouldReFocus();
        }
    }

    CompositorGlobalShortcut {
        name: "lock"
        description: "Locks the screen"

        onPressed: {
            root.lock()
        }
    }

    CompositorGlobalShortcut {
        name: "lockFocus"
        description: "Re-focuses the lock screen. This is because Hyprland after waking up for whatever reason"
            + "decides to keyboard-unfocus the lock screen"

        onPressed: {
            lockContext.shouldReFocus();
        }
    }

    function initIfReady() {
        if (root._startupInitDone || !Config.ready || !Persistent.ready) return;
        root._startupInitDone = true;
        if (Config.options.lock.launchOnStartup && Persistent.isNewHyprlandInstance) {
            root.lock();
        } else {
            KeyringStorage.fetchKeyringData();
            GlobalStates.startupLockPending = false;
        }
    }
    Connections {
        target: Config
        function onReadyChanged() {
            root.initIfReady();
        }
    }
    Connections {
        target: Persistent
        function onReadyChanged() {
            root.initIfReady();
        }
    }
}