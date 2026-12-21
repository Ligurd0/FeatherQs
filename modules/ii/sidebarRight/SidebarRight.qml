import qs
import qs.services
import qs.modules.common
import QtQuick
import Quickshell.Io
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: root
    property int sidebarWidth: Appearance.sizes.sidebarWidth
    readonly property bool centerOnly: Config.options.bar.layouts.leftLayout.length === 0 && Config.options.bar.layouts.rightLayout.length === 0 && !Config.options.bar.vertical
    readonly property real barCenterOnlyOffset: (Config.options.bar.centerOnlyReserveFrame && root.centerOnly)
        ? Config.options.bar.frameThickness
        : Appearance.sizes.barHeight
    property bool panelLoaded: GlobalStates.sidebarRightOpen

    Connections {
        target: GlobalStates
        function onSidebarRightOpenChanged() {
            if (GlobalStates.sidebarRightOpen) {
                unloadTimer.stop();
                root.panelLoaded = true;
            } else {
                unloadTimer.restart();
            }
        }
    }

    Timer {
        id: unloadTimer
        interval: 3000
        repeat: false
        onTriggered: {
            if (!GlobalStates.sidebarRightOpen) {
                root.panelLoaded = false;
            }
        }
    }

    Loader {
        id: panelLoader
        active: root.panelLoaded || (Config?.options?.sidebar?.keepRightSidebarLoaded ?? false)

        sourceComponent: PanelWindow {
            id: panelWindow

            readonly property bool animatedEntrance: WM.compositor !== "hyprland"
            property bool reallyVisible: false
            visible: reallyVisible

            Component.onCompleted: {
                reallyVisible = GlobalStates.sidebarRightOpen;
                if (visible) GlobalFocusGrab.addDismissable(panelWindow);
            }
            Component.onDestruction: {
                GlobalFocusGrab.removeDismissable(panelWindow);
            }

            Connections {
                target: GlobalStates
                function onSidebarRightOpenChanged() {
                    if (GlobalStates.sidebarRightOpen) {
                        closeAnimTimer.stop();
                        panelWindow.reallyVisible = true;
                    } else if (panelWindow.animatedEntrance) {
                        closeAnimTimer.restart();
                    } else {
                        panelWindow.reallyVisible = false;
                    }
                }
            }

            Timer {
                id: closeAnimTimer
                interval: 150
                onTriggered: panelWindow.reallyVisible = false
            }

            function hide() {
                GlobalStates.sidebarRightOpen = false;
            }

            onVisibleChanged: {
                if (visible) {
                    GlobalFocusGrab.addDismissable(panelWindow);
                } else {
                    GlobalFocusGrab.removeDismissable(panelWindow);
                }
            }

            Connections {
                target: GlobalFocusGrab
                function onDismissed() {
                    panelWindow.hide();
                }
            }

            readonly property int effectiveSidebarWidth: Math.min(root.sidebarWidth, Math.max(320, (panelWindow.screen?.width ?? root.sidebarWidth) - 16))
            exclusiveZone: 0
            implicitWidth: effectiveSidebarWidth
            WlrLayershell.namespace: "quickshell:sidebarRight"
            WlrLayershell.keyboardFocus: GlobalStates.sidebarRightOpen ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
            color: "transparent"

            anchors {
                top: true
                right: true
                bottom: true
                left: animatedEntrance
            }

            margins {
                top: {
                    if (Config.options.bar.bottom) return 0;
                    if (Config?.options.bar.autoHide.enable) return 0;
                    if (!centerOnly) return 0;
                    switch (Config.options.bar.cornerStyle) {
                    case 0:
                    case 4:
                    case 6: return -root.barCenterOnlyOffset;
                    case 1: return -root.barCenterOnlyOffset + Appearance.sizes.hyprlandGapsOut;
                    case 2: return -root.barCenterOnlyOffset + Appearance.sizes.hyprlandGapsOut;
                    case 3: return -root.barCenterOnlyOffset - Appearance.sizes.hyprlandGapsOut;
                    default: return 0;
                    }
                }
                bottom: {
                    if (!Config.options.bar.bottom) return 0;
                    if (Config?.options.bar.autoHide.enable) return 0;
                    if (!centerOnly) return 0;
                    switch (Config.options.bar.cornerStyle) {
                    case 0:
                    case 4:
                    case 6: return -root.barCenterOnlyOffset;
                    case 1: return -root.barCenterOnlyOffset + Appearance.sizes.hyprlandGapsOut;
                    case 2: return -root.barCenterOnlyOffset + Appearance.sizes.hyprlandGapsOut;
                    case 3: return -root.barCenterOnlyOffset - Appearance.sizes.hyprlandGapsOut;
                    default: return 0;
                    }
                }
            }

            Item {
                anchors.fill: parent

                MouseArea {
                    id: outsideClickArea
                    anchors.fill: parent
                    enabled: panelWindow.animatedEntrance
                    visible: panelWindow.animatedEntrance
                    onClicked: panelWindow.hide()
                }

                Item {
                    id: entranceWrapper
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: panelWindow.effectiveSidebarWidth
                    clip: true

                    readonly property bool open: GlobalStates.sidebarRightOpen
                    property real cachedParentWidth: sidebarWidth
                    readonly property real restX: cachedParentWidth - width
                    x: panelWindow.animatedEntrance ? (open ? restX : cachedParentWidth) : restX

                    Connections {
                        target: entranceWrapper.parent
                        function onWidthChanged() {
                            if (entranceWrapper.parent.width > 0)
                                entranceWrapper.cachedParentWidth = entranceWrapper.parent.width;
                        }
                    }

                    Behavior on x {
                        enabled: panelWindow.animatedEntrance
                        NumberAnimation {
                            duration: entranceWrapper.open
                                ? Appearance.animation.sidebarSlideEnter.duration
                                : Appearance.animation.sidebarSlideExit.duration
                            easing.type: entranceWrapper.open
                                ? Appearance.animation.sidebarSlideEnter.type
                                : Appearance.animation.sidebarSlideExit.type
                            easing.bezierCurve: entranceWrapper.open
                                ? Appearance.animation.sidebarSlideEnter.bezierCurve
                                : Appearance.animation.sidebarSlideExit.bezierCurve
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: (mouse) => { mouse.accepted = true }
                        z: -1
                    }

                    Loader {
                        id: sidebarContentLoader
                        active: panelWindow.reallyVisible || Config?.options.sidebar.keepRightSidebarLoaded
                        anchors {
                            fill: parent
                            margins: Appearance.sizes.hyprlandGapsOut
                            leftMargin: Appearance.sizes.elevationMargin
                        }
                        width: panelWindow.effectiveSidebarWidth - Appearance.sizes.hyprlandGapsOut - Appearance.sizes.elevationMargin
                        height: parent.height - Appearance.sizes.hyprlandGapsOut * 2

                        focus: GlobalStates.sidebarRightOpen
                        Keys.onPressed: event => {
                            if (event.key === Qt.Key_Escape) {
                                panelWindow.hide();
                            }
                        }

                        sourceComponent: SidebarRightContent {}
                    }
                }
            }
        }
    }

    IpcHandler {
        target: "sidebarRight"

        function toggle(): void {
            GlobalStates.sidebarRightOpen = !GlobalStates.sidebarRightOpen;
        }

        function close(): void {
            GlobalStates.sidebarRightOpen = false;
        }

        function open(): void {
            GlobalStates.sidebarRightOpen = true;
        }
    }

    CompositorGlobalShortcut {
        name: "sidebarRightToggle"
        description: "Toggles right sidebar on press"

        onPressed: {
            GlobalStates.sidebarRightOpen = !GlobalStates.sidebarRightOpen;
        }
    }
    CompositorGlobalShortcut {
        name: "sidebarRightOpen"
        description: "Opens right sidebar on press"

        onPressed: {
            GlobalStates.sidebarRightOpen = true;
        }
    }
    CompositorGlobalShortcut {
        name: "sidebarRightClose"
        description: "Closes right sidebar on press"

        onPressed: {
            GlobalStates.sidebarRightOpen = false;
        }
    }
}