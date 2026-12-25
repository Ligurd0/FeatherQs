pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import qs.services

/**
 * Provides access to some Hyprland data not available in Quickshell.Hyprland.
 */
Singleton {
    id: root
    property var windowList: []
    property var addresses: []
    property var windowByAddress: ({})
    property var biggestWindowByWorkspace: ({})
    property string focusedWindowAddress: ""
    property var workspaces: []
    property var workspaceIds: []
    property var workspaceById: ({})
    property var activeWorkspace: null
    property var monitors: []
    property var layers: ({})

    // Convenient stuff

    function toplevelsForWorkspace(workspace) {
        return ToplevelManager.toplevels.values.filter(toplevel => {
            const address = `0x${toplevel.HyprlandToplevel?.address}`;
            var win = HyprlandData.windowByAddress[address];
            return win?.workspace?.id === workspace;
        })
    }

    function hyprlandClientsForWorkspace(workspace) {
        return root.windowList.filter(win => win.workspace.id === workspace);
    }

    function clientForToplevel(toplevel) {
        if (!toplevel || !toplevel.HyprlandToplevel) {
            return null;
        }
        const address = `0x${toplevel?.HyprlandToplevel?.address}`;
        return root.windowByAddress[address];
    }

    // Internals

    property bool _pendingClients: false
    property bool _pendingMonitors: false
    property bool _pendingLayers: false
    property bool _pendingWorkspaces: false

    Timer {
        id: eventDebounceTimer
        interval: 80
        repeat: false
        onTriggered: {
            if (WM.compositor !== "hyprland") return;
            if (root._pendingClients) {
                getClients.running = false;
                getClients.running = true;
                root._pendingClients = false;
            }
            if (root._pendingMonitors) {
                getMonitors.running = false;
                getMonitors.running = true;
                root._pendingMonitors = false;
            }
            if (root._pendingLayers) {
                getLayers.running = false;
                getLayers.running = true;
                root._pendingLayers = false;
            }
            if (root._pendingWorkspaces) {
                getWorkspaces.running = false;
                getWorkspaces.running = true;
                getActiveWorkspace.running = false;
                getActiveWorkspace.running = true;
                root._pendingWorkspaces = false;
            }
        }
    }

    function queueUpdate(clients = false, workspaces = false, monitors = false, layers = false) {
        if (WM.compositor !== "hyprland") return;
        if (clients) root._pendingClients = true;
        if (workspaces) root._pendingWorkspaces = true;
        if (monitors) root._pendingMonitors = true;
        if (layers) root._pendingLayers = true;
        eventDebounceTimer.restart();
    }

    function updateWindowList() {
        queueUpdate(true, false, false, false);
    }

    function updateLayers() {
        queueUpdate(false, false, false, true);
    }

    function updateMonitors() {
        queueUpdate(false, false, true, false);
    }

    function updateWorkspaces() {
        queueUpdate(false, true, false, false);
    }

    function updateAll() {
        queueUpdate(true, true, true, true);
    }

    function biggestWindowForWorkspace(workspaceId) {
        return root.biggestWindowByWorkspace[workspaceId] ?? null;
    }

    Component.onCompleted: {
        if (WM.compositor === "hyprland") {
            getClients.running = true;
            getActiveWindow.running = true;
            getMonitors.running = true;
            getWorkspaces.running = true;
            getActiveWorkspace.running = true;
        }
    }

    Connections {
        target: Quickshell.screens[0] ?? null
        ignoreUnknownSignals: true
        function onWidthChanged() {
            root.updateMonitors();
        }
        function onHeightChanged() {
            root.updateMonitors();
        }
    }

    readonly property var _ignoredEvents: ({
        openlayer: true, closelayer: true, screencast: true, submap: true,
        activelayout: true, bell: true, ignoregrouplock: true, lockgroups: true,
        togglegroup: true, configreloaded: true, custom: true, windowtitle: true,
        activewindow: true
    })

    Connections {
        target: Hyprland
        enabled: WM.compositor === "hyprland"

        function onRawEvent(event) {
            const name = event.name;
            if (root._ignoredEvents[name]) return;

            if (name === "activewindowv2") {
                const rawAddr = (event.data ?? "").trim();
                const addr = rawAddr ? (rawAddr.startsWith("0x") ? rawAddr : `0x${rawAddr}`) : "";
                root.focusedWindowAddress = addr;
                if (root.activeWorkspace && root.activeWorkspace.lastwindow !== addr) {
                    root.activeWorkspace.lastwindow = addr;
                }
                return;
            }

            if (name === "windowtitlev2") {
                const data = event.data ?? "";
                const commaIdx = data.indexOf(",");
                if (commaIdx > 0) {
                    const rawAddr = data.substring(0, commaIdx);
                    const addr = rawAddr.startsWith("0x") ? rawAddr : `0x${rawAddr}`;
                    const title = data.substring(commaIdx + 1);
                    const existing = root.windowByAddress[addr];
                    if (existing && existing.title !== title) {
                        existing.title = title;
                        const nextMap = Object.assign({}, root.windowByAddress);
                        nextMap[addr] = existing;
                        root.windowByAddress = nextMap;
                    }
                }
                return;
            }

            if (name.startsWith("workspace") || name.startsWith("createworkspace") || name.startsWith("destroyworkspace") || name.startsWith("moveworkspace") || name === "renameworkspace") {
                root.queueUpdate(false, true, true, false);
            } else if (name.startsWith("activespecial")) {
                root.queueUpdate(false, true, true, false);
            } else if (name.startsWith("openwindow") || name.startsWith("closewindow") || name.startsWith("movewindow")) {
                root.queueUpdate(true, true, false, false);
            } else if (name === "fullscreen" || name === "changefloatingmode" || name === "pin" || name === "urgent" || name === "minimize") {
                root.queueUpdate(true, false, false, false);
            } else if (name.startsWith("monitor") || name === "focusedmon") {
                root.queueUpdate(false, true, true, false);
            }
        }
    }

    Process {
        id: getActiveWindow
        command: ["hyprctl", "activewindow", "-j"]
        stdout: StdioCollector {
            id: activeWindowCollector
            onStreamFinished: {
                try {
                    const win = JSON.parse(activeWindowCollector.text);
                    const rawAddr = (win?.address ?? "").trim();
                    root.focusedWindowAddress = rawAddr ? (rawAddr.startsWith("0x") ? rawAddr : `0x${rawAddr}`) : "";
                } catch (e) {}
            }
        }
    }

    Process {
        id: getClients
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            id: clientsCollector
            onStreamFinished: {
                try {
                    const list = JSON.parse(clientsCollector.text);
                    const tempWinByAddress = {};
                    const tempAddresses = new Array(list.length);
                    const tempBiggestByWs = {};
                    const tempBiggestArea = {};
                    for (let i = 0; i < list.length; ++i) {
                        const win = list[i];
                        tempWinByAddress[win.address] = win;
                        tempAddresses[i] = win.address;
                        const wsId = win.workspace?.id;
                        if (wsId !== undefined) {
                            const area = (win.size?.[0] ?? 0) * (win.size?.[1] ?? 0);
                            if (tempBiggestByWs[wsId] === undefined || area > tempBiggestArea[wsId]) {
                                tempBiggestByWs[wsId] = win;
                                tempBiggestArea[wsId] = area;
                            }
                        }
                    }
                    root.windowList = list;
                    root.windowByAddress = tempWinByAddress;
                    root.addresses = tempAddresses;
                    root.biggestWindowByWorkspace = tempBiggestByWs;
                } catch (e) {
                    console.error("[HyprlandData] Failed to parse clients:", e);
                }
            }
        }
    }

    Process {
        id: getMonitors
        command: ["hyprctl", "monitors", "-j"]
        stdout: StdioCollector {
            id: monitorsCollector
            onStreamFinished: {
                try {
                    root.monitors = JSON.parse(monitorsCollector.text);
                } catch (e) {
                    console.error("[HyprlandData] Failed to parse monitors:", e);
                }
            }
        }
    }

    Process {
        id: getLayers
        command: ["hyprctl", "layers", "-j"]
        stdout: StdioCollector {
            id: layersCollector
            onStreamFinished: {
                try {
                    root.layers = JSON.parse(layersCollector.text);
                } catch (e) {
                    console.error("[HyprlandData] Failed to parse layers:", e);
                }
            }
        }
    }

    Process {
        id: getWorkspaces
        command: ["hyprctl", "workspaces", "-j"]
        stdout: StdioCollector {
            id: workspacesCollector
            onStreamFinished: {
                try {
                    var rawWorkspaces = JSON.parse(workspacesCollector.text);
                    root.workspaces = rawWorkspaces.filter(ws => ws.id >= 1 && ws.id <= 100);
                    let tempWorkspaceById = {};
                    for (var i = 0; i < root.workspaces.length; ++i) {
                        var ws = root.workspaces[i];
                        tempWorkspaceById[ws.id] = ws;
                    }
                    root.workspaceById = tempWorkspaceById;
                    root.workspaceIds = root.workspaces.map(ws => ws.id);
                } catch (e) {
                    console.error("[HyprlandData] Failed to parse workspaces:", e);
                }
            }
        }
    }

    Process {
        id: getActiveWorkspace
        command: ["hyprctl", "activeworkspace", "-j"]
        stdout: StdioCollector {
            id: activeWorkspaceCollector
            onStreamFinished: {
                try {
                    root.activeWorkspace = JSON.parse(activeWorkspaceCollector.text);
                } catch (e) {
                    console.error("[HyprlandData] Failed to parse active workspace:", e);
                }
            }
        }
    }
}