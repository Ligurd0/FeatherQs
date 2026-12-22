pragma ComponentBehavior: Bound
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.panels.lock
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland

LockScreen {
    id: root

    property var savedWorkspaces: ({})
    property var pushedTargets: ({})
    property string lastProcessedLockWall: ""
    property bool lastProcessedDarkmode: Appearance.m3colors.darkmode
    property string _pendingLockWall: ""
    property bool _pendingDarkmode: true
    property bool _lockMetaLoaded: false
    readonly property string lockMetaPath: FileUtils.trimFileProtocol(`${Directories.state}/user/generated/colors-lock.meta`)

    function ensureLockThemePrepared() {
        if (!Config.ready) return
        const lockWall = FileUtils.trimFileProtocol(Config.options.background.lockWall ?? "")
        if (lockWall === "") return
        const dark = Appearance.m3colors.darkmode
        if (lockWall === root.lastProcessedLockWall && dark === root.lastProcessedDarkmode) return
        if (lockThemeProc.running) return
        root._pendingLockWall = lockWall
        root._pendingDarkmode = dark
        lockThemeProc.command = [
            FileUtils.trimFileProtocol(Directories.wallpaperSwitchScriptPath),
            "--mode", dark ? "dark" : "light",
            "--colors_lock",
            "--image", lockWall
        ]
        lockThemeProc.running = true
    }

    function occupiedWorkspaceIds() {
        var ids = new Set()
        var list = Hyprland.workspaces.values
        for (var k = 0; k < list.length; ++k) {
            if ((list[k].toplevels?.values?.length ?? 0) > 0) {
                ids.add(list[k].id)
            }
        }
        return ids
    }

    function nearestEmptyWorkspace(from, taken) {
        var id = Math.max(from, 0) + 1
        while (taken.has(id)) {
            id++
        }
        return id
    }

    function pushWorkspaces() {
        var currents = {}
        var taken = root.occupiedWorkspaceIds()
        const multiScreen = Quickshell.screens.length > 1
        for (var i = 0; i < Quickshell.screens.length; ++i) {
            var current = Hyprland.monitorFor(Quickshell.screens[i])?.activeWorkspace?.id
            if (current == undefined) {
                return
            }
            currents[Quickshell.screens[i].name] = current
            taken.add(current)
        }

        var saved = {}
        var targets = {}
        for (var name in currents) {
            if (root.pushedTargets[name] === currents[name]) {
                saved[name] = root.savedWorkspaces[name]
                targets[name] = currents[name]
                continue
            }
            var target = root.nearestEmptyWorkspace(currents[name], taken)
            taken.add(target)
            saved[name] = currents[name]
            targets[name] = target
            if (multiScreen) {
                Hyprland.dispatch(`hl.dsp.focus({monitor="${name}"})`)
            }
            Hyprland.dispatch(`hl.dsp.focus({workspace=${target}})`)
        }
        root.savedWorkspaces = saved
        root.pushedTargets = targets
    }

    Timer {
        id: restoreTimer
        interval: 150
        repeat: false
        onTriggered: {
            const multiScreen = Quickshell.screens.length > 1
            for (var j = 0; j < Quickshell.screens.length; ++j) {
                var monName = Quickshell.screens[j].name
                var wsId = root.savedWorkspaces[monName]
                if (wsId !== undefined) {
                    if (multiScreen) {
                        Hyprland.dispatch(`hl.dsp.focus({monitor="${monName}"})`)
                    }
                    Hyprland.dispatch(`hl.dsp.focus({workspace=${wsId}})`)
                }
            }
            root.pushedTargets = ({})
        }
    }

    Timer {
        id: precomputeLockThemeTimer
        interval: 1200
        repeat: false
        onTriggered: {
            if (!GlobalStates.screenLocked && root._lockMetaLoaded) {
                root.ensureLockThemePrepared()
            }
        }
    }

    FileView {
        id: lockMetaView
        path: Qt.resolvedUrl(root.lockMetaPath)
        printErrors: false
        onLoaded: {
            const raw = lockMetaView.text().trim()
            const sep = raw.lastIndexOf("|")
            if (sep > 0) {
                root.lastProcessedLockWall = raw.slice(0, sep)
                root.lastProcessedDarkmode = (raw.slice(sep + 1) === "dark")
            }
            root._lockMetaLoaded = true
            precomputeLockThemeTimer.restart()
        }
        onLoadFailed: {
            root._lockMetaLoaded = true
            precomputeLockThemeTimer.restart()
        }
    }

    Component.onCompleted: {
        // Ensure lock theme precompute runs even if FileView has already settled on load.
        if (Config.ready) precomputeLockThemeTimer.restart()
    }

    lockSurface: LockSurface {
        context: root.context
    }

    Process {
        id: lockThemeProc
        onExited: (exitCode) => {
            if (exitCode !== 0) return
            const wall = root._pendingLockWall
            const dark = root._pendingDarkmode
            root.lastProcessedLockWall = wall
            root.lastProcessedDarkmode = dark
            lockMetaView.setText(`${wall}|${dark ? "dark" : "light"}`)
            MaterialThemeLoader.reloadLockTheme()
            if (GlobalStates.screenLocked) {
                MaterialThemeLoader.useLockTheme()
            }
            // If settings changed while running, re-run once for the latest selection.
            if (!GlobalStates.screenLocked) {
                const curWall = FileUtils.trimFileProtocol(Config.options.background.lockWall ?? "")
                if (curWall !== "" && (curWall !== wall || Appearance.m3colors.darkmode !== dark)) {
                    root.ensureLockThemePrepared()
                }
            }
        }
    }

    Connections {
        target: Config
        function onReadyChanged() {
            if (Config.ready) precomputeLockThemeTimer.restart()
        }
    }

    Connections {
        target: Config.options.background
        function onLockWallChanged() {
            if (!GlobalStates.screenLocked) precomputeLockThemeTimer.restart()
        }
    }

    Connections {
        target: Appearance.m3colors
        function onDarkmodeChanged() {
            if (!GlobalStates.screenLocked) precomputeLockThemeTimer.restart()
        }
    }

    Connections {
        target: GlobalStates
        function onScreenLockedChanged() {
            if (GlobalStates.screenLocked) {
                restoreTimer.stop()
                if (Config.options.background.lockWall !== "") {
                    MaterialThemeLoader.useLockTheme()
                    root.ensureLockThemePrepared()
                }

                if (WM.compositor === "niri") {
                    return;
                }

                root.pushWorkspaces()
            } else {
                if (Config.options.background.lockWall !== "") {
                    MaterialThemeLoader.useLiveTheme()
                }
                if (WM.compositor !== "niri") {
                    restoreTimer.start()
                }
            }
        }
    }

    Variants {
        model: Quickshell.screens
        delegate: Scope {
            required property ShellScreen modelData
            property bool shouldPush: GlobalStates.screenLocked
            property string targetMonitorName: modelData.name
            property int verticalMovementDistance: modelData.height
            property int horizontalSqueeze: modelData.width * 0.2
        }
    }
}
