pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs
import qs.modules.common
import qs.services

/**
 * Exposes the active Hyprland Xkb keyboard layout name and code for indicators.
 */
Singleton {
    id: root
    // You can read these
    property list<string> layoutCodes: []
    property var cachedLayoutCodes: ({})
    property string currentLayoutName: ""
    property string currentLayoutCode: ""
    property int currentLayoutIndex: 0
    property string mainKeyboardName: ""
    // For the service
    property var baseLayoutFilePath: "/usr/share/X11/xkb/rules/base.lst"
    property bool needsLayoutRefresh: false
    property bool _syncingVirtual: false

    // Update the layout code according to the layout name (Hyprland gives the name not the code)
    onCurrentLayoutNameChanged: root.updateLayoutCode()
    onCurrentLayoutCodeChanged: {
        const idx = root.layoutCodes.indexOf(root.currentLayoutCode);
        if (idx >= 0) {
            root.currentLayoutIndex = idx;
        }
    }
    function updateLayoutCode() {
        if (WM.compositor !== "hyprland") return;
        if (cachedLayoutCodes.hasOwnProperty(currentLayoutName)) {
            root.currentLayoutCode = cachedLayoutCodes[currentLayoutName];
        } else {
            getLayoutProc.running = true;
        }
    }

    function switchLayout(index) {
        if (WM.compositor !== "hyprland") return;
        const target = Math.max(0, Math.floor(index));
        root._syncingVirtual = true;
        Quickshell.execDetached(["hyprctl", "switchxkblayout", "all", String(target)]);
        syncVirtualGuardTimer.restart();
    }

    function switchNextLayout() {
        if (WM.compositor !== "hyprland") return;
        const count = root.layoutCodes.length;
        if (count > 1) {
            const cur = root.layoutCodes.indexOf(root.currentLayoutCode);
            const base = cur >= 0 ? cur : root.currentLayoutIndex;
            const nextIdx = (base + 1) % count;
            root.currentLayoutIndex = nextIdx;
            root.switchLayout(nextIdx);
        } else {
            Quickshell.execDetached(["hyprctl", "switchxkblayout", "current", "next"]);
        }
    }

    function syncVirtualKeyboards() {
        if (WM.compositor !== "hyprland" || root.layoutCodes.length <= 1) return;
        const idx = root.layoutCodes.indexOf(root.currentLayoutCode);
        const targetIdx = idx >= 0 ? idx : root.currentLayoutIndex;
        root._syncingVirtual = true;
        Quickshell.execDetached(["hyprctl", "switchxkblayout", "ydotoold-virtual-device", String(targetIdx)]);
        syncVirtualGuardTimer.restart();
    }

    Timer {
        id: syncVirtualGuardTimer
        interval: 250
        repeat: false
        onTriggered: root._syncingVirtual = false
    }

    Timer {
        id: syncVirtualDebounceTimer
        interval: 80
        repeat: false
        onTriggered: root.syncVirtualKeyboards()
    }

    Connections {
        target: GlobalStates
        function onOskOpenChanged() {
            if (GlobalStates.oskOpen) root.syncVirtualKeyboards();
        }
    }

    // Get the layout code from the base.lst file by grabbing the line with the current layout name
    Process {
        id: getLayoutProc
        command: ["cat", root.baseLayoutFilePath]

        stdout: StdioCollector {
            id: layoutCollector

            onStreamFinished: {
                const lines = layoutCollector.text.split("\n");
                const targetDescription = root.currentLayoutName;
                const foundLine = lines.find(line => {
                    // Skip comment lines and empty lines
                    if (!line.trim() || line.trim().startsWith('!'))
                        return false;

                    // Match layout: (whitespace + ) key + whitespace + description
                    const matchLayout = line.match(/^\s*(\S+)\s+(.+)$/);
                    if (matchLayout && matchLayout[2] === targetDescription) {
                        root.cachedLayoutCodes[matchLayout[2]] = matchLayout[1];
                        root.currentLayoutCode = matchLayout[1];
                        return true;
                    }

                    // Match variant: (whitespace + ) variant + whitespace + key + whitespace + description
                    const matchVariant = line.match(/^\s*(\S+)\s+(\S+)\s+(.+)$/);
                    if (matchVariant && matchVariant[3] === targetDescription) {
                        const complexLayout = matchVariant[2] + matchVariant[1];
                        root.cachedLayoutCodes[matchVariant[3]] = complexLayout;
                        root.currentLayoutCode = complexLayout;
                        return true;
                    }
                    
                    return false;
                });
            }
        }
    }

    // Find out available layouts and current active layout. Should only be necessary on init
    Process {
        id: fetchLayoutsProc
        running: WM.compositor === "hyprland"
        command: ["hyprctl", "-j", "devices"]

        stdout: StdioCollector {
            id: devicesCollector
            onStreamFinished: {
                try {
                    const parsedOutput = JSON.parse(devicesCollector.text);
                    const keyboards = parsedOutput["keyboards"] ?? [];
                    const hyprlandKeyboard = keyboards.find(kb => kb.main === true) ?? keyboards[0];
                    if (!hyprlandKeyboard) return;
                    root.mainKeyboardName = hyprlandKeyboard["name"] ?? "";
                    root.layoutCodes = (hyprlandKeyboard["layout"] ?? "").split(",").filter(Boolean);
                    root.currentLayoutIndex = hyprlandKeyboard["active_layout_index"] ?? 0;
                    root.currentLayoutName = hyprlandKeyboard["active_keymap"] ?? "";
                } catch (e) {
                    console.log("[HyprlandXkb] devices parse error:", e);
                }
            }
        }
    }

    // Update the layout name when it changes
    Connections {
        target: Hyprland
        enabled: WM.compositor === "hyprland"
        function onRawEvent(event) {
            if (event.name === "activelayout") {
                if (root.needsLayoutRefresh) {
                    root.needsLayoutRefresh = false;
                    fetchLayoutsProc.running = true;
                }

                if (root.layoutCodes.length <= 1) return;

                const dataString = event.data;
                const commaIdx = dataString.indexOf(",");
                if (commaIdx < 0) return;
                const kbName = dataString.substring(0, commaIdx);
                root.currentLayoutName = dataString.substring(commaIdx + 1);

                if (GlobalStates.oskOpen && !root._syncingVirtual && kbName !== "ydotoold-virtual-device") {
                    syncVirtualDebounceTimer.restart();
                }
            } else if (event.name == "configreloaded") {
                root.needsLayoutRefresh = true;
            }
        }
    }
}