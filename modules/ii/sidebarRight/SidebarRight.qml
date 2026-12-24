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
    property bool _prewarmTriggered: false

    Timer {
        id: prewarmTimer
        interval: 750
        repeat: false
        running: Config.ready && !root.panelLoaded && !root._prewarmTriggered && (Config?.options?.sidebar?.keepRightSidebarLoaded ?? false)
        onTriggered: {
            root._prewarmTriggered = true;
            root.panelLoaded = true;
        }
    }

    Connections {
        target: GlobalStates
        function onSidebarRightOpenChanged() {
            if (GlobalStates.sidebarRightOpen) {
                prewarmTimer.stop();
                unloadTimer.stop();
                root.panelLoaded = true;
            } else {
                unloadTimer.restart();
            }
        }
    }

    Timer {
        id: unloadTimer
        interval: 60000
        repeat: false
        onTriggered: {
            if (!GlobalStates.sidebarRightOpen && !(Config?.options?.sidebar?.keepRightSidebarLoaded ?? false)) {
                root.panelLoaded = false;
            }
        }
    }

    Loader {
        id: panelLoader
        active: root.panelLoaded || (root._prewarmTriggered && (Config?.options?.sidebar?.keepRightSidebarLoaded ?? false))

        sourceComponent: PanelWindow {
            id: panelWindow

            readonly property bool useFullMask: WM.compositor !== "hyprland"
            property bool isShown: false
            visible: true

            function snapHideForLock() {
                if (!panelWindow.isShown && !openSlideAnim.running && !closeSlideAnim.running && !GlobalStates.sidebarRightOpen) return;
                openSlideAnim.stop();
                closeSlideAnim.stop();
                GlobalFocusGrab.removeDismissable(panelWindow);
                panelWindow.isShown = false;
                entranceWrapper.x = entranceWrapper.closedX;
            }

            function playOpen() {
                if (GlobalStates.screenLocked) return;
                closeSlideAnim.stop();
                const wasHidden = !panelWindow.isShown;
                panelWindow.isShown = true;
                GlobalFocusGrab.addDismissable(panelWindow);
                if (wasHidden) entranceWrapper.x = entranceWrapper.closedX;
                openSlideAnim.restart();
                sidebarContentLoader.forceActiveFocus();
            }

            function playClose() {
                if (GlobalStates.screenLocked) {
                    panelWindow.snapHideForLock();
                    return;
                }
                openSlideAnim.stop();
                GlobalFocusGrab.removeDismissable(panelWindow);
                if (panelWindow.isShown) closeSlideAnim.restart();
            }

            Component.onCompleted: {
                if (GlobalStates.sidebarRightOpen) {
                    panelWindow.playOpen();
                } else {
                    entranceWrapper.x = entranceWrapper.closedX;
                }
            }
            Component.onDestruction: {
                GlobalFocusGrab.removeDismissable(panelWindow);
            }

            Connections {
                target: GlobalStates
                function onSidebarRightOpenChanged() {
                    if (GlobalStates.sidebarRightOpen) panelWindow.playOpen();
                    else panelWindow.playClose();
                }
                function onScreenLockedChanged() {
                    if (GlobalStates.screenLocked) {
                        panelWindow.snapHideForLock();
                        if (GlobalStates.sidebarRightOpen) {
                            GlobalStates.sidebarRightOpen = false;
                        }
                    }
                }
            }

            function hide() {
                GlobalStates.sidebarRightOpen = false;
            }

            Connections {
                target: GlobalFocusGrab
                function onDismissed() {
                    if (GlobalStates.sidebarRightOpen) panelWindow.hide();
                }
            }

            readonly property int effectiveSidebarWidth: Math.min(root.sidebarWidth, Math.max(320, (panelWindow.screen?.width ?? root.sidebarWidth) - 16))
            exclusiveZone: 0
            implicitWidth: effectiveSidebarWidth
            WlrLayershell.namespace: "quickshell:sidebarRight"
            WlrLayershell.keyboardFocus: (GlobalStates.sidebarRightOpen && !GlobalStates.screenLocked) ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
            color: "transparent"

            mask: Region {
                item: (GlobalStates.sidebarRightOpen && !GlobalStates.screenLocked) ? (panelWindow.useFullMask ? fullMaskArea : sidebarMaskArea) : null
            }

            anchors {
                top: true
                right: true
                bottom: true
                left: panelWindow.useFullMask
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

                Item {
                    id: fullMaskArea
                    anchors.fill: parent
                }

                Item {
                    id: sidebarMaskArea
                    x: entranceWrapper.restX
                    y: 0
                    width: entranceWrapper.width
                    height: parent.height
                }

                MouseArea {
                    id: outsideClickArea
                    anchors.fill: parent
                    enabled: panelWindow.useFullMask && GlobalStates.sidebarRightOpen
                    visible: panelWindow.useFullMask && GlobalStates.sidebarRightOpen
                    onClicked: panelWindow.hide()
                }

                Item {
                    id: entranceWrapper
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    width: panelWindow.effectiveSidebarWidth
                    clip: true
                    visible: !GlobalStates.screenLocked && (panelWindow.isShown || openSlideAnim.running || closeSlideAnim.running)

                    property real cachedParentWidth: sidebarWidth
                    readonly property real restX: panelWindow.useFullMask ? (cachedParentWidth - width) : 0
                    readonly property real closedX: panelWindow.useFullMask ? cachedParentWidth : width

                    function syncIdlePosition() {
                        if (openSlideAnim.running || closeSlideAnim.running) return;
                        entranceWrapper.x = GlobalStates.sidebarRightOpen ? entranceWrapper.restX : entranceWrapper.closedX;
                    }

                    onRestXChanged: syncIdlePosition()
                    onClosedXChanged: syncIdlePosition()

                    Connections {
                        target: entranceWrapper.parent
                        function onWidthChanged() {
                            if (entranceWrapper.parent.width > 0)
                                entranceWrapper.cachedParentWidth = entranceWrapper.parent.width;
                        }
                    }

                    NumberAnimation {
                        id: openSlideAnim
                        target: entranceWrapper
                        property: "x"
                        to: entranceWrapper.restX
                        duration: Math.round(270 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.emphasizedDecel
                    }

                    NumberAnimation {
                        id: closeSlideAnim
                        target: entranceWrapper
                        property: "x"
                        to: entranceWrapper.closedX
                        duration: Math.round(210 / Appearance.animation.speedScale)
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.emphasizedAccel
                        onFinished: {
                            if (!GlobalStates.sidebarRightOpen) panelWindow.isShown = false;
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: (mouse) => { mouse.accepted = true }
                        z: -1
                    }

                    Loader {
                        id: sidebarContentLoader
                        active: true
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