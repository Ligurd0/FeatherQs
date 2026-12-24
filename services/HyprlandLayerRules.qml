pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import qs.modules.common
import qs.services

Singleton {
    id: root

    readonly property string instantPanelsNs: "^quickshell:(overview|sidebarLeft|sidebarRight|settings|osk)$"
    readonly property string barAndDockNs: "^quickshell:(bar|verticalBar|dock|notificationPopup)$"
    readonly property string noXrayStaticNs: "^quickshell:(background|screenframe|screenCorners)$"
    readonly property string bareShellNs: "^quickshell$"
    readonly property string antiXrayNs: "^quickshell:(wallpaperSelector|desktopMenu|mediaControls|equalizer|onScreenDisplay|dropshelf|popup|popupMorph|polkit|overlay|session)$"

    readonly property bool transparencyEnabled: Config.options?.appearance?.transparency?.enable ?? false
    property bool _initialized: false

    function load() {
        root._initialized = true;
        root._applyNow();
    }

    function scheduleApply() {
        if (!root._initialized || WM.compositor !== "hyprland") return;
        applyDebounce.restart();
    }

    function _buildLua() {
        const lines = [
            `hl.layer_rule({ match = { namespace = "${root.instantPanelsNs}" }, no_anim = true })`,
            `hl.layer_rule({ match = { namespace = "${root.instantPanelsNs}" }, xray = false })`,
        ];
        if (root.transparencyEnabled) {
            lines.push(`hl.layer_rule({ match = { namespace = "${root.instantPanelsNs}" }, blur = true })`);
            lines.push(`hl.layer_rule({ match = { namespace = "${root.instantPanelsNs}" }, ignore_alpha = 0.79 })`);
            lines.push(`hl.layer_rule({ match = { namespace = "${root.barAndDockNs}" }, blur = true })`);
            lines.push(`hl.layer_rule({ match = { namespace = "${root.barAndDockNs}" }, ignore_alpha = 0.79 })`);
        } else {
            lines.push(`hl.layer_rule({ match = { namespace = "${root.instantPanelsNs}" }, blur = false })`);
            lines.push(`hl.layer_rule({ match = { namespace = "${root.instantPanelsNs}" }, ignore_alpha = 1 })`);
            lines.push(`hl.layer_rule({ match = { namespace = "${root.barAndDockNs}" }, blur = false })`);
            lines.push(`hl.layer_rule({ match = { namespace = "${root.barAndDockNs}" }, ignore_alpha = 1 })`);
        }
        lines.push(`hl.layer_rule({ match = { namespace = "${root.barAndDockNs}" }, xray = false })`);
        lines.push(`hl.layer_rule({ match = { namespace = "${root.noXrayStaticNs}" }, xray = false })`);
        lines.push(`hl.layer_rule({ match = { namespace = "${root.bareShellNs}" }, no_anim = true, xray = false, blur = false, ignore_alpha = 1 })`);
        lines.push(`hl.layer_rule({ match = { namespace = "${root.antiXrayNs}" }, xray = false })`);
        return lines.join("; ");
    }

    function _applyNow() {
        if (WM.compositor !== "hyprland") return;
        applyProc.running = false;
        applyProc.command = ["hyprctl", "eval", root._buildLua()];
        applyProc.running = true;
    }

    onTransparencyEnabledChanged: {
        if (Config.ready) root.scheduleApply();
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
            if (event.name === "configreloaded") root.scheduleApply();
        }
    }

    Timer {
        id: applyDebounce
        interval: 50
        repeat: false
        onTriggered: root._applyNow()
    }

    Process {
        id: applyProc
    }
}
