pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Wayland
import qs
import qs.services
import qs.modules.common

Scope {
    id: root

    component EdgeStrip: PanelWindow {
        id: strip
        required property string edge
        required property var targetScreen

        screen: targetScreen
        visible: TabletMode.enabled && Config.options.osk.edgeGestures && !GlobalStates.screenLocked
            && (edge !== "bottom" || !GlobalStates.oskOpen)
        exclusionMode: ExclusionMode.Ignore
        exclusiveZone: 0
        WlrLayershell.namespace: `quickshell:touchEdge:${edge}`
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        color: "transparent"

        readonly property bool isHorizontalEdge: edge === "top" || edge === "bottom"
        readonly property bool isPortrait: (targetScreen?.height ?? 0) > (targetScreen?.width ?? 0)
        readonly property int horizCornerClearance: isPortrait ? 104 : 260
        readonly property int bottomClearance: Config.options.bar.bottom ? (Appearance.sizes.barHeight + 12) : 44

        anchors {
            left: edge === "left" || isHorizontalEdge
            right: edge === "right" || isHorizontalEdge
            top: edge === "top" || !isHorizontalEdge
            bottom: edge === "bottom" || !isHorizontalEdge
        }

        margins {
            top: isHorizontalEdge ? 0 : 44
            bottom: isHorizontalEdge ? 0 : bottomClearance
            left: isHorizontalEdge ? horizCornerClearance : 0
            right: isHorizontalEdge ? horizCornerClearance : 0
        }

        implicitWidth: isHorizontalEdge ? 0 : (isPortrait ? 18 : 12)
        implicitHeight: isHorizontalEdge ? (edge === "bottom" ? (isPortrait ? 10 : 8) : (isPortrait ? 16 : 10)) : 0

        Item {
            id: hitArea
            anchors.fill: parent

            PointHandler {
                id: touchTracker
                acceptedDevices: PointerDevice.TouchScreen
            }

            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.LeftButton
                preventStealing: true

                property real startX: 0
                property real startY: 0
                property bool triggered: false
                property bool isTouch: false

                onPressed: mouse => {
                    isTouch = touchTracker.active || TouchOsk.wasRecentTouch(700);
                    startX = mouse.x;
                    startY = mouse.y;
                    triggered = false;
                }

                onPositionChanged: mouse => {
                    if (!isTouch && (touchTracker.active || TouchOsk.wasRecentTouch(700))) {
                        isTouch = true;
                    }
                    if (!isTouch || triggered) return;
                    const dx = mouse.x - startX;
                    const dy = mouse.y - startY;
                    const threshold = 26;
                    const ratio = 1.15;

                    if (strip.edge === "left") {
                        if (dx >= threshold && Math.abs(dx) > Math.abs(dy) * ratio) {
                            triggered = true;
                            TouchOsk.suppressBriefly(800);
                            if (GlobalStates.sidebarRightOpen) {
                                GlobalStates.sidebarRightOpen = false;
                            } else {
                                GlobalStates.sidebarLeftOpen = !GlobalStates.sidebarLeftOpen;
                            }
                        }
                    } else if (strip.edge === "right") {
                        if (dx <= -threshold && Math.abs(dx) > Math.abs(dy) * ratio) {
                            triggered = true;
                            TouchOsk.suppressBriefly(800);
                            if (GlobalStates.sidebarLeftOpen) {
                                GlobalStates.sidebarLeftOpen = false;
                            } else {
                                GlobalStates.sidebarRightOpen = !GlobalStates.sidebarRightOpen;
                            }
                        }
                    } else if (strip.edge === "top") {
                        if (dy >= threshold && Math.abs(dy) > Math.abs(dx) * ratio) {
                            triggered = true;
                            TouchOsk.suppressBriefly(800);
                            GlobalStates.overviewOpen = !GlobalStates.overviewOpen;
                        }
                    } else if (strip.edge === "bottom") {
                        if (dy <= -threshold && Math.abs(dy) > Math.abs(dx) * ratio) {
                            triggered = true;
                            TouchOsk.autoOpened = false;
                            GlobalStates.oskOpen = true;
                        }
                    }
                }

                onReleased: {
                    triggered = false;
                    isTouch = false;
                }

                onCanceled: {
                    triggered = false;
                    isTouch = false;
                }
            }
        }
    }

    Variants {
        model: Quickshell.screens

        Scope {
            required property var modelData
            EdgeStrip { edge: "left"; targetScreen: modelData }
            EdgeStrip { edge: "right"; targetScreen: modelData }
            EdgeStrip { edge: "top"; targetScreen: modelData }
            EdgeStrip { edge: "bottom"; targetScreen: modelData }
        }
    }
}
