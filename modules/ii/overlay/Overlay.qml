import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: root

    property bool panelLoaded: false
    property int idleUnloadMs: 300000
    readonly property bool overlayRequested: GlobalStates.overlayOpen && !GlobalStates.screenLocked
    readonly property bool hasPinned: OverlayContext.hasPinnedWidgets || OverlayContext.anyOpenPinned

    property Component regionComponent: Component {
        Region {}
    }

    Component.onCompleted: {
        GlobalStates.overlayOpen = false;
        OverlayContext.animOpen = false;
        OverlayContext.contentShown = false;
        if (root.hasPinned) {
            root.panelLoaded = true;
        }
    }

    Timer {
        id: prewarmTimer
        interval: 1700
        repeat: false
        running: Config.ready && Persistent.ready && !root.panelLoaded && !root.hasPinned
        onTriggered: {
            if (!root.panelLoaded) {
                root.panelLoaded = true;
                if (!root.overlayRequested && !root.hasPinned) idleUnloadTimer.restart();
            }
        }
    }

    Timer {
        id: closeAnimTimer
        interval: OverlayContext.animDuration + 15
        onTriggered: {
            if (!root.overlayRequested) {
                OverlayContext.contentShown = false;
                OverlayContext.clearClosingWidgets();
                if (!root.hasPinned) idleUnloadTimer.restart();
            }
        }
    }

    Timer {
        id: idleUnloadTimer
        interval: root.idleUnloadMs
        onTriggered: {
            if (!root.overlayRequested && !root.hasPinned) {
                OverlayContext.animOpen = false;
                OverlayContext.contentShown = false;
                OverlayContext.clearClosingWidgets();
                root.panelLoaded = false;
                Qt.callLater(() => gc());
            }
        }
    }

    onHasPinnedChanged: {
        if (root.hasPinned) {
            prewarmTimer.stop();
            idleUnloadTimer.stop();
            if (!root.panelLoaded) {
                root.panelLoaded = true;
            }
        } else if (root.panelLoaded && !root.overlayRequested && !closeAnimTimer.running) {
            idleUnloadTimer.restart();
        }
    }

    onOverlayRequestedChanged: {
        if (root.overlayRequested) {
            prewarmTimer.stop();
            closeAnimTimer.stop();
            idleUnloadTimer.stop();
            if (!root.panelLoaded) {
                root.panelLoaded = true;
            }
        } else if (root.panelLoaded) {
            TouchOsk.suppressBriefly(700);
            if (GlobalStates.screenLocked) {
                closeAnimTimer.stop();
                OverlayContext.animOpen = false;
                OverlayContext.contentShown = false;
                OverlayContext.clearClosingWidgets();
            } else {
                closeAnimTimer.restart();
            }
        }
    }

    Loader {
        id: overlayLoader
        active: root.panelLoaded
        sourceComponent: PanelWindow {
            id: overlayWindow
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "quickshell:overlay"
            WlrLayershell.layer: WlrLayer.Overlay
            // Use OnDemand for pinned widgets to allow focus switching with mouse clicks
            WlrLayershell.keyboardFocus: root.overlayRequested
                ? WlrKeyboardFocus.OnDemand
                : ((!GlobalStates.screenLocked && OverlayContext.clickableWidgets.length > 0) ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None)
            visible: true
            color: "transparent"

            property list<Region> clickableRegions: []

            function rebuildClickableRegions() {
                const old = overlayWindow.clickableRegions;
                const next = [];
                if (!GlobalStates.screenLocked) {
                    for (let i = 0; i < OverlayContext.clickableWidgets.length; i++) {
                        const widget = OverlayContext.clickableWidgets[i];
                        if (widget) {
                            next.push(root.regionComponent.createObject(overlayWindow, { item: widget }));
                        }
                    }
                }
                overlayWindow.clickableRegions = next;
                for (let i = 0; i < old.length; i++) {
                    if (old[i]) old[i].destroy();
                }
            }

            mask: Region {
                item: root.overlayRequested ? fullMaskArea : null
                regions: overlayWindow.clickableRegions
            }

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            Item {
                id: fullMaskArea
                anchors.fill: parent
            }

            function syncOpenState(fromCompleted) {
                if (root.overlayRequested) {
                    OverlayContext.contentShown = true;
                    GlobalFocusGrab.addDismissable(overlayWindow);
                    overlayContent.forceActiveFocus();
                    if (fromCompleted) {
                        Qt.callLater(() => {
                            if (overlayWindow && root.overlayRequested) {
                                OverlayContext.animOpen = true;
                                overlayContent.forceActiveFocus();
                            }
                        });
                    } else {
                        OverlayContext.animOpen = true;
                    }
                } else {
                    OverlayContext.animOpen = false;
                    GlobalFocusGrab.removeDismissable(overlayWindow);
                }
            }

            Component.onCompleted: {
                rebuildClickableRegions();
                syncOpenState(true);
            }
            Component.onDestruction: {
                GlobalFocusGrab.removeDismissable(overlayWindow);
                OverlayContext.animOpen = false;
                OverlayContext.contentShown = false;
                OverlayContext.clearClosingWidgets();
                const old = overlayWindow.clickableRegions;
                overlayWindow.clickableRegions = [];
                for (let i = 0; i < old.length; i++) {
                    if (old[i]) old[i].destroy();
                }
            }

            Connections {
                target: root
                function onOverlayRequestedChanged() {
                    overlayWindow.syncOpenState(false);
                }
            }

            Connections {
                target: OverlayContext
                function onClickableWidgetsChanged() {
                    overlayWindow.rebuildClickableRegions();
                }
            }

            Connections {
                target: GlobalFocusGrab
                function onDismissed() {
                    if (GlobalStates.overlayOpen) GlobalStates.overlayOpen = false;
                }
            }

            Connections {
                target: GlobalStates
                function onScreenLockedChanged() {
                    overlayWindow.rebuildClickableRegions();
                    if (GlobalStates.screenLocked) {
                        closeAnimTimer.stop();
                        GlobalFocusGrab.removeDismissable(overlayWindow);
                        OverlayContext.animOpen = false;
                        OverlayContext.contentShown = false;
                        OverlayContext.clearClosingWidgets();
                        if (GlobalStates.overlayOpen) {
                            GlobalStates.overlayOpen = false;
                        }
                    }
                }
            }

            OverlayContent {
                id: overlayContent
                anchors.fill: parent
            }
        }
    }

    IpcHandler {
        target: "overlay"

        function toggle(): void {
            GlobalStates.overlayOpen = !GlobalStates.overlayOpen;
        }
        function open(): void {
            GlobalStates.overlayOpen = true;
        }
        function close(): void {
            GlobalStates.overlayOpen = false;
        }
    }

    CompositorGlobalShortcut {
        name: "overlayToggle"
        description: "Toggles overlay on press"

        onPressed: {
            GlobalStates.overlayOpen = !GlobalStates.overlayOpen;
        }
    }
}
